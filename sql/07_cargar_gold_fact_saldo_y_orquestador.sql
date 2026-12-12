/* =====================================================================
   Script 07: HECHO 2 - FactSaldoCuenta (INCREMENTAL) y orquestador
   ---------------------------------------------------------------------
   gold.usp_CargarFactSaldoCuenta -> saldos mensuales por cuenta
   gold.usp_CargarGold            -> dimensiones + 2 hechos
   dbo.usp_EjecutarMedallion      -> Bronze -> Silver -> Gold

   Reglas de saldos (enunciado):
     - Solo las transacciones aprobadas (Estado = 'A') afectan saldos.
     - Las transferencias ya vienen como 2 movimientos en FactTransaccion
       (debito en la cuenta origen, credito en la cuenta destino).
     - Saldo inicial del primer periodo = saldo inicial de la cuenta.
     - Saldo inicial de los siguientes = saldo final del mes anterior.
     - Saldo en CRC = SaldoFinal * tipo de cambio de CIERRE del periodo
       (ultimo tipo de cambio publicado hasta el fin de mes).

   Carga INCREMENTAL de saldos (no se borra ni se recalcula todo):
     Para cada cuenta se calcula el mes desde el que hay que recalcular:
       a) cuenta sin saldos todavia       -> desde su mes de saldo inicial
       b) llegaron movimientos nuevos     -> desde el mes mas antiguo de
          (FechaCarga del movimiento         esos movimientos (cubre
           > ultima carga de sus saldos)     transacciones atrasadas)
       c) aparecio un mes nuevo en datos  -> desde el mes siguiente al
                                             ultimo periodo calculado
     Se toma el menor de b) y c). El saldo de arranque es el SaldoFinal
     del mes anterior ya guardado en FactSaldoCuenta. Los periodos
     recalculados se aplican con MERGE (actualiza o inserta).
     Las cuentas sin cambios no se tocan.
   ===================================================================== */
USE BFN_Medallion;
GO

CREATE OR ALTER PROCEDURE gold.usp_CargarFactSaldoCuenta
AS
BEGIN
    SET NOCOUNT ON;

    /* Ultimo mes con movimientos en el hecho de transacciones */
    DECLARE @MesFin DATE = (SELECT DATEFROMPARTS(YEAR(MAX(FechaTransaccion)), MONTH(MAX(FechaTransaccion)), 1)
                            FROM gold.FactTransaccion);
    IF @MesFin IS NULL RETURN;

    DROP TABLE IF EXISTS #Recalculo;
    DROP TABLE IF EXISTS #Periodo;

    /* Paso 1: por cada cuenta, desde que mes hay que recalcular */
    SELECT x.IdCuentaDW, x.IdMonedaDW, x.SaldoInicial, x.MesInicio,
           MesDesde = CASE
                        WHEN x.UltimoMes IS NULL THEN x.MesInicio                          -- a)
                        WHEN x.MesNuevoMovimiento IS NOT NULL
                             AND x.MesNuevoMovimiento <= DATEADD(MONTH, 1, x.UltimoMes)
                             THEN x.MesNuevoMovimiento                                     -- b)
                        ELSE DATEADD(MONTH, 1, x.UltimoMes)                                -- c)
                      END
    INTO #Recalculo
    FROM (
        SELECT dc.IdCuentaDW, dc.IdMonedaDW, si.SaldoInicial,
               DATEFROMPARTS(YEAR(si.FechaSaldoInicial), MONTH(si.FechaSaldoInicial), 1) AS MesInicio,
               u.UltimoMes, u.UltimaCarga,
               nv.MesNuevoMovimiento
        FROM gold.DimCuenta dc
        JOIN silver.SaldoInicialCuenta si ON si.IdCuenta = dc.IdCuentaOrigen
        OUTER APPLY (   -- estado actual de los saldos de la cuenta
            SELECT MAX(DATEFROMPARTS(s.PeriodoAnio, s.PeriodoMes, 1)) AS UltimoMes,
                   MAX(s.FechaCarga)                                AS UltimaCarga
            FROM gold.FactSaldoCuenta s
            WHERE s.IdCuentaDW = dc.IdCuentaDW
        ) u
        OUTER APPLY (   -- movimientos aprobados cargados despues del ultimo calculo
            SELECT MIN(DATEFROMPARTS(YEAR(f.FechaTransaccion), MONTH(f.FechaTransaccion), 1)) AS MesNuevoMovimiento
            FROM gold.FactTransaccion f
            WHERE f.IdCuentaDW = dc.IdCuentaDW
              AND f.Estado = 'A'
              AND f.FechaCarga > u.UltimaCarga
        ) nv
    ) x;

    -- Nunca antes del mes del saldo inicial; y nada que hacer si ya esta al dia
    UPDATE #Recalculo SET MesDesde = MesInicio WHERE MesDesde < MesInicio;
    DELETE FROM #Recalculo WHERE MesDesde > @MesFin;

    IF NOT EXISTS (SELECT 1 FROM #Recalculo) RETURN;

    /* Paso 2: calcular los periodos MesDesde..@MesFin de cada cuenta */
    DECLARE @MesMin DATE = (SELECT MIN(MesDesde) FROM #Recalculo);

    ;WITH Meses AS (
        SELECT @MesMin AS Mes
        UNION ALL
        SELECT DATEADD(MONTH, 1, Mes) FROM Meses WHERE Mes < @MesFin
    ),
    Base AS (   -- saldo con el que arranca el recalculo
        SELECT r.IdCuentaDW, r.IdMonedaDW, r.MesDesde,
               CASE WHEN r.MesDesde = r.MesInicio THEN r.SaldoInicial
                    ELSE ISNULL(ant.SaldoFinal, r.SaldoInicial) END AS SaldoArranque
        FROM #Recalculo r
        LEFT JOIN gold.FactSaldoCuenta ant
               ON ant.IdCuentaDW  = r.IdCuentaDW
              AND ant.PeriodoAnio = YEAR(DATEADD(MONTH, -1, r.MesDesde))
              AND ant.PeriodoMes  = MONTH(DATEADD(MONTH, -1, r.MesDesde))
    ),
    Mov AS (    -- movimientos aprobados por cuenta y mes
        SELECT f.IdCuentaDW,
               DATEFROMPARTS(YEAR(f.FechaTransaccion), MONTH(f.FechaTransaccion), 1) AS Mes,
               SUM(CASE WHEN f.TipoMovimiento = 'C' THEN f.MontoOriginal ELSE 0 END) AS Creditos,
               SUM(CASE WHEN f.TipoMovimiento = 'D' THEN f.MontoOriginal ELSE 0 END) AS Debitos,
               SUM(CASE WHEN tt.Codigo = 'COMISION' THEN f.MontoOriginal ELSE 0 END) AS Comisiones
        FROM gold.FactTransaccion f
        JOIN gold.DimTipoTransaccion tt ON tt.IdTipoTransaccionDW = f.IdTipoTransaccionDW
        JOIN #Recalculo r ON r.IdCuentaDW = f.IdCuentaDW
        WHERE f.Estado = 'A'
          AND f.FechaTransaccion >= r.MesDesde
        GROUP BY f.IdCuentaDW, DATEFROMPARTS(YEAR(f.FechaTransaccion), MONTH(f.FechaTransaccion), 1)
    ),
    Grilla AS ( -- un renglon por cuenta y mes (aunque no tenga movimientos)
        SELECT b.IdCuentaDW, b.IdMonedaDW, b.SaldoArranque, me.Mes,
               ISNULL(mv.Creditos, 0)   AS Creditos,
               ISNULL(mv.Debitos, 0)    AS Debitos,
               ISNULL(mv.Comisiones, 0) AS Comisiones
        FROM Base b
        JOIN Meses me ON me.Mes >= b.MesDesde
        LEFT JOIN Mov mv ON mv.IdCuentaDW = b.IdCuentaDW AND mv.Mes = me.Mes
    )
    SELECT g.IdCuentaDW, g.IdMonedaDW, g.Mes, g.Creditos, g.Debitos, g.Comisiones,
           g.SaldoArranque
             + SUM(g.Creditos - g.Debitos) OVER (PARTITION BY g.IdCuentaDW ORDER BY g.Mes
                                                 ROWS UNBOUNDED PRECEDING) AS SaldoFinal
    INTO #Periodo
    FROM Grilla g
    OPTION (MAXRECURSION 0);

    /* Paso 3: aplicar con MERGE (actualiza periodos existentes, inserta nuevos) */
    MERGE gold.FactSaldoCuenta AS t
    USING (
        SELECT p.IdCuentaDW,
               CONVERT(INT, CONVERT(CHAR(8), EOMONTH(p.Mes), 112)) AS IdFecha,
               p.IdMonedaDW,
               YEAR(p.Mes)  AS PeriodoAnio,
               MONTH(p.Mes) AS PeriodoMes,
               p.SaldoFinal - (p.Creditos - p.Debitos) AS SaldoInicial,   -- = saldo final del mes anterior
               p.Creditos, p.Debitos, p.Comisiones, p.SaldoFinal,
               tc.TipoCambio,
               ROUND(p.SaldoFinal * tc.TipoCambio, 2) AS SaldoFinalCRC
        FROM #Periodo p
        JOIN gold.DimMoneda dm ON dm.IdMonedaDW = p.IdMonedaDW
        OUTER APPLY (   -- tipo de cambio de cierre del periodo
            SELECT CASE WHEN dm.EsBase = 1 THEN CAST(1 AS DECIMAL(18,4))
                        ELSE (SELECT TOP (1) t.TipoCambioCRC
                              FROM silver.TipoCambio t
                              WHERE t.CodigoMoneda = dm.CodigoISO
                                AND t.FechaTipoCambio <= EOMONTH(p.Mes)
                              ORDER BY t.FechaTipoCambio DESC)
                   END AS TipoCambio
        ) tc
    ) AS s
    ON  t.IdCuentaDW  = s.IdCuentaDW
    AND t.PeriodoAnio = s.PeriodoAnio
    AND t.PeriodoMes  = s.PeriodoMes
    WHEN MATCHED THEN
        UPDATE SET IdFecha = s.IdFecha, IdMonedaDW = s.IdMonedaDW, SaldoInicial = s.SaldoInicial,
                   TotalCreditos = s.Creditos, TotalDebitos = s.Debitos, TotalComisiones = s.Comisiones,
                   SaldoFinal = s.SaldoFinal, TipoCambioCierre = s.TipoCambio, SaldoFinalCRC = s.SaldoFinalCRC,
                   FechaCarga = SYSDATETIME()
    WHEN NOT MATCHED BY TARGET THEN
        INSERT (IdCuentaDW, IdFecha, IdMonedaDW, PeriodoAnio, PeriodoMes, SaldoInicial, TotalCreditos,
                TotalDebitos, TotalComisiones, SaldoFinal, TipoCambioCierre, SaldoFinalCRC)
        VALUES (s.IdCuentaDW, s.IdFecha, s.IdMonedaDW, s.PeriodoAnio, s.PeriodoMes, s.SaldoInicial, s.Creditos,
                s.Debitos, s.Comisiones, s.SaldoFinal, s.TipoCambio, s.SaldoFinalCRC);
END;
GO

/* ---------------------------------------------------------------------
   Orquestador de la capa Gold: dimensiones primero, luego los hechos
   --------------------------------------------------------------------- */
CREATE OR ALTER PROCEDURE gold.usp_CargarGold
AS
BEGIN
    SET NOCOUNT ON;
    EXEC gold.usp_CargarDimFecha;
    EXEC gold.usp_CargarDimensiones;
    EXEC gold.usp_CargarFactTransaccion;   -- Hecho 1
    EXEC gold.usp_CargarFactSaldoCuenta;   -- Hecho 2 (usa el Hecho 1)
END;
GO

/* ---------------------------------------------------------------------
   Orquestador general: Bronze -> Silver -> Gold
   Todo en una transaccion: si un paso falla, no queda nada a medias.
   --------------------------------------------------------------------- */
CREATE OR ALTER PROCEDURE dbo.usp_EjecutarMedallion
    @RutaArchivos NVARCHAR(260) = N'C:\SQLData\BFN\'
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    BEGIN TRY
        BEGIN TRANSACTION;

        EXEC bronze.usp_CargarBronze @RutaArchivos = @RutaArchivos;
        EXEC silver.usp_CargarSilver;
        EXEC gold.usp_CargarGold;

        COMMIT TRANSACTION;
        PRINT 'Carga Medallion completada: Bronze -> Silver -> Gold.';
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH
END;
GO

/* Ejecucion:
   EXEC dbo.usp_EjecutarMedallion @RutaArchivos = N'C:\SQLData\BFN\';
*/
