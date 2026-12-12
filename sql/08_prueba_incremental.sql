/* =====================================================================
   Script 08: Prueba de carga INCREMENTAL de los 2 hechos
   ---------------------------------------------------------------------
   Inserta 6 transacciones nuevas en BFN_Operacional (todas en colones,
   Estado 'A', cuentas activas en CRC):
     k=1..3  transacciones simples (deposito, retiro, pago) - 2026-01-15
     k=4..5  transferencias (cuenta -> cuenta)                - 2026-01-15
     k=6     deposito ATRASADO con fecha 2025-06-15
             (prueba que los saldos se recalculan desde junio 2025
              solo para esa cuenta)

   Pasos de la prueba:
     1. Carga inicial:  EXEC dbo.usp_EjecutarMedallion ...
        -> FactTransaccion = 5984, FactSaldoCuenta = 3900
     2. Reproceso sin cambios: EXEC dbo.usp_EjecutarMedallion ...
        -> no cambia ningun conteo (no hay duplicados)
     3. Ejecutar la PARTE A de este script (inserta en el origen).
     4. EXEC dbo.usp_EjecutarMedallion ...
        -> Bronze/Silver Transaccion: +6
        -> FactTransaccion: +8 (4 simples + 2 transferencias x 2)
        -> FactSaldoCuenta: siguen 3900 filas, pero se ACTUALIZAN solo
           los periodos de las cuentas afectadas
     5. Ejecutar la PARTE B (consultas de comprobacion).
   ===================================================================== */

/* =========================== PARTE A ============================== */
USE BFN_Operacional;
GO
SET NOCOUNT ON;

IF EXISTS (SELECT 1 FROM dbo.Transaccion WHERE NumeroReferencia LIKE 'REF-PRUEBA-INC-%')
BEGIN
    PRINT 'Las transacciones de prueba ya existen. No se insertan de nuevo.';
    RETURN;
END;

DECLARE @MaxTx BIGINT = (SELECT ISNULL(MAX(IdTransaccion), 0) FROM dbo.Transaccion);

;WITH CuentasCRC AS (   -- cuentas activas en colones (moneda base)
    SELECT c.IdCuenta, c.CodigoSucursal, c.IdMoneda,
           ROW_NUMBER() OVER (ORDER BY c.IdCuenta) AS n
    FROM dbo.Cuenta c
    JOIN dbo.Moneda m ON m.IdMoneda = c.IdMoneda AND m.EsBase = 1
    WHERE c.Estado = 'A'
),
Tipo AS (
    SELECT IdTipoTransaccion, Codigo FROM dbo.TipoTransaccion
),
PlanPrueba AS (   -- k = numero de prueba
    SELECT 1 AS k, 1 AS ctaO, NULL AS ctaD, 'DEPOSITO'      AS Codigo, CAST(15000.00 AS DECIMAL(18,2)) AS Monto, '2026-01-15 09:00:00' AS Fecha UNION ALL
    SELECT 2,      2,         NULL,         'RETIRO',                  25000.00,                                '2026-01-15 10:00:00' UNION ALL
    SELECT 3,      3,         NULL,         'PAGO',                     5000.00,                                '2026-01-15 11:00:00' UNION ALL
    SELECT 4,      4,         5,            'TRANSFERENCIA',           40000.00,                                '2026-01-15 12:00:00' UNION ALL
    SELECT 5,      6,         7,            'TRANSFERENCIA',           12500.00,                                '2026-01-15 13:00:00' UNION ALL
    SELECT 6,      8,         NULL,         'DEPOSITO',               100000.00,                                '2025-06-15 10:00:00'
)
INSERT INTO dbo.Transaccion (IdTransaccion, IdCuentaOrigen, IdCuentaDestino, CodigoSucursal, IdTipoTransaccion,
                             IdMoneda, FechaTransaccion, FechaRegistro, Monto, Descripcion, NumeroReferencia, Estado)
SELECT @MaxTx + p.k,
       o.IdCuenta,
       d.IdCuenta,
       o.CodigoSucursal,
       t.IdTipoTransaccion,
       o.IdMoneda,
       p.Fecha,                                  -- FechaTransaccion es VARCHAR en el origen
       SYSDATETIME(),
       p.Monto,
       CONCAT('Prueba carga incremental ', p.k),
       CONCAT('REF-PRUEBA-INC-', p.k),
       'A'
FROM PlanPrueba p
JOIN CuentasCRC o     ON o.n = p.ctaO
LEFT JOIN CuentasCRC d ON d.n = p.ctaD
JOIN Tipo t           ON t.Codigo = p.Codigo;

SELECT IdRegistroOrigen, IdTransaccion, IdCuentaOrigen, IdCuentaDestino, FechaTransaccion, Monto, NumeroReferencia
FROM dbo.Transaccion
WHERE NumeroReferencia LIKE 'REF-PRUEBA-INC-%'
ORDER BY IdRegistroOrigen;
GO

/* Ahora ejecutar la carga:
   USE BFN_Medallion;
   EXEC dbo.usp_EjecutarMedallion @RutaArchivos = N'C:\SQLData\BFN\';
*/

/* =========================== PARTE B ============================== */
USE BFN_Medallion;
GO

-- B1. Las transacciones de prueba en cada capa
SELECT 'bronze' AS Capa, COUNT(*) AS Filas FROM bronze.Transaccion WHERE NumeroReferencia LIKE 'REF-PRUEBA-INC-%'
UNION ALL
SELECT 'silver', COUNT(*) FROM silver.Transaccion WHERE NumeroReferencia LIKE 'REF-PRUEBA-INC-%'
UNION ALL
SELECT 'gold (movimientos)', COUNT(*) FROM gold.FactTransaccion WHERE NumeroReferencia LIKE 'REF-PRUEBA-INC-%';

-- B2. Movimientos generados (las transferencias tienen D y C)
SELECT f.NumeroReferencia, tt.Codigo, f.TipoMovimiento, c.NumeroCuenta AS CuentaAfectada,
       f.MontoOriginal, f.MontoCRC, f.FechaTransaccion, f.FechaCarga
FROM gold.FactTransaccion f
JOIN gold.DimTipoTransaccion tt ON tt.IdTipoTransaccionDW = f.IdTipoTransaccionDW
JOIN gold.DimCuenta c           ON c.IdCuentaDW = f.IdCuentaDW
WHERE f.NumeroReferencia LIKE 'REF-PRUEBA-INC-%'
ORDER BY f.NumeroReferencia, f.TipoMovimiento DESC;

-- B3. Saldos recalculados en esta corrida (FechaCarga mas reciente)
SELECT c.NumeroCuenta, s.PeriodoAnio, s.PeriodoMes, s.SaldoInicial, s.TotalCreditos,
       s.TotalDebitos, s.SaldoFinal, s.SaldoFinalCRC, s.FechaCarga
FROM gold.FactSaldoCuenta s
JOIN gold.DimCuenta c ON c.IdCuentaDW = s.IdCuentaDW
WHERE s.FechaCarga >= (SELECT MAX(FechaCarga) FROM gold.FactTransaccion)
ORDER BY c.NumeroCuenta, s.PeriodoAnio, s.PeriodoMes;
-- Se espera: 7 cuentas de enero 2026 (1 periodo c/u) y la cuenta del
-- deposito atrasado con 8 periodos (junio 2025 a enero 2026).
GO

/* ---------- Deshacer la prueba (opcional) ----------
   Para volver al estado original hay que recrear las capas y volver
   a cargar (las capas guardan lo que ya se proceso):
   USE BFN_Operacional;
   DELETE FROM dbo.Transaccion WHERE NumeroReferencia LIKE 'REF-PRUEBA-INC-%';
   -- luego ejecutar de nuevo los scripts 01, 03 y 05 y la carga completa.
*/
