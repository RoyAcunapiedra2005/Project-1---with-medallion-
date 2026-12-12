/* =====================================================================
   Script 06: Carga Silver -> GOLD (dimensiones y FactTransaccion)
   ---------------------------------------------------------------------
   gold.usp_CargarDimFecha        -> calendario (anios completos)
   gold.usp_CargarDimensiones     -> MERGE de las demas dimensiones (SCD 1)
   gold.usp_CargarFactTransaccion -> HECHO 1: movimientos (INCREMENTAL)

   Las dimensiones se cargan ANTES que los hechos.
   ===================================================================== */
USE BFN_Medallion;
GO

/* ---------------------------------------------------------------------
   1) DimFecha: rango tomado de los datos, anios completos.
      Solo inserta las fechas que faltan (re-ejecutable).
   --------------------------------------------------------------------- */
CREATE OR ALTER PROCEDURE gold.usp_CargarDimFecha
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Min DATE, @Max DATE;

    SELECT @Min = MIN(d), @Max = MAX(d)
    FROM (
        SELECT CAST(FechaTransaccion AS DATE) AS d FROM silver.Transaccion
        UNION ALL SELECT FechaSaldoInicial FROM silver.SaldoInicialCuenta
    ) x;

    IF @Min IS NULL RETURN;

    DECLARE @Inicio DATE = DATEFROMPARTS(YEAR(@Min), 1, 1);
    DECLARE @Fin    DATE = DATEFROMPARTS(YEAR(@Max), 12, 31);

    ;WITH Calendario AS (
        SELECT @Inicio AS Fecha
        UNION ALL
        SELECT DATEADD(DAY, 1, Fecha) FROM Calendario WHERE Fecha < @Fin
    )
    INSERT INTO gold.DimFecha (IdFecha, Fecha, Anio, Trimestre, Mes, NombreMes, Dia, NombreDia, EsFinDeMes)
    SELECT CONVERT(INT, CONVERT(CHAR(8), c.Fecha, 112)),
           c.Fecha,
           YEAR(c.Fecha),
           DATEPART(QUARTER, c.Fecha),
           MONTH(c.Fecha),
           CHOOSE(MONTH(c.Fecha), 'Enero','Febrero','Marzo','Abril','Mayo','Junio','Julio',
                                  'Agosto','Septiembre','Octubre','Noviembre','Diciembre'),
           DAY(c.Fecha),
           -- 1900-01-01 fue lunes: el calculo no depende de SET DATEFIRST ni del idioma
           CHOOSE(DATEDIFF(DAY, '19000101', c.Fecha) % 7 + 1,
                  'Lunes','Martes','Miercoles','Jueves','Viernes','Sabado','Domingo'),
           CASE WHEN c.Fecha = EOMONTH(c.Fecha) THEN 1 ELSE 0 END
    FROM Calendario c
    WHERE NOT EXISTS (SELECT 1 FROM gold.DimFecha d WHERE d.Fecha = c.Fecha)
    OPTION (MAXRECURSION 0);
END;
GO

/* ---------------------------------------------------------------------
   2) Dimensiones (SCD tipo 1: inserta nuevas, sobrescribe cambios)
   --------------------------------------------------------------------- */
CREATE OR ALTER PROCEDURE gold.usp_CargarDimensiones
AS
BEGIN
    SET NOCOUNT ON;

    /* ---- DimMoneda ---- */
    MERGE gold.DimMoneda AS t
    USING silver.Moneda AS s
    ON t.IdMonedaOrigen = s.IdMoneda
    WHEN MATCHED AND EXISTS (SELECT s.CodigoISO, s.Nombre, s.EsBase
                             EXCEPT SELECT t.CodigoISO, t.Nombre, t.EsBase)
        THEN UPDATE SET CodigoISO = s.CodigoISO, Nombre = s.Nombre, EsBase = s.EsBase
    WHEN NOT MATCHED BY TARGET
        THEN INSERT (IdMonedaOrigen, CodigoISO, Nombre, EsBase)
             VALUES (s.IdMoneda, s.CodigoISO, s.Nombre, s.EsBase);

    /* ---- DimSucursal ---- */
    MERGE gold.DimSucursal AS t
    USING silver.Sucursal AS s
    ON t.IdSucursalOrigen = s.IdSucursal
    WHEN MATCHED AND EXISTS (SELECT s.CodigoSucursal, s.Nombre, s.Provincia, s.Canton, s.Estado
                             EXCEPT SELECT t.CodigoSucursal, t.Nombre, t.Provincia, t.Canton, t.Estado)
        THEN UPDATE SET CodigoSucursal = s.CodigoSucursal, Nombre = s.Nombre, Provincia = s.Provincia,
                        Canton = s.Canton, Estado = s.Estado
    WHEN NOT MATCHED BY TARGET
        THEN INSERT (IdSucursalOrigen, CodigoSucursal, Nombre, Provincia, Canton, Estado)
             VALUES (s.IdSucursal, s.CodigoSucursal, s.Nombre, s.Provincia, s.Canton, s.Estado);

    /* ---- DimCliente ---- */
    MERGE gold.DimCliente AS t
    USING silver.Cliente AS s
    ON t.IdClienteOrigen = s.IdCliente
    WHEN MATCHED AND EXISTS (SELECT s.Identificacion, s.NombreCompleto, s.Correo, s.Telefono, s.FechaNacimiento, s.Estado
                             EXCEPT SELECT t.Identificacion, t.NombreCompleto, t.Correo, t.Telefono, t.FechaNacimiento, t.Estado)
        THEN UPDATE SET Identificacion = s.Identificacion, NombreCompleto = s.NombreCompleto, Correo = s.Correo,
                        Telefono = s.Telefono, FechaNacimiento = s.FechaNacimiento, Estado = s.Estado
    WHEN NOT MATCHED BY TARGET
        THEN INSERT (IdClienteOrigen, Identificacion, NombreCompleto, Correo, Telefono, FechaNacimiento, Estado)
             VALUES (s.IdCliente, s.Identificacion, s.NombreCompleto, s.Correo, s.Telefono, s.FechaNacimiento, s.Estado);

    /* ---- DimTipoTransaccion ---- */
    MERGE gold.DimTipoTransaccion AS t
    USING silver.TipoTransaccion AS s
    ON t.IdTipoTransaccionOrigen = s.IdTipoTransaccion
    WHEN MATCHED AND EXISTS (SELECT s.Codigo, s.Nombre, s.RequiereDestino, s.NaturalezaOrigen, s.NaturalezaDestino
                             EXCEPT SELECT t.Codigo, t.Nombre, t.RequiereDestino, t.NaturalezaOrigen, t.NaturalezaDestino)
        THEN UPDATE SET Codigo = s.Codigo, Nombre = s.Nombre, RequiereDestino = s.RequiereDestino,
                        NaturalezaOrigen = s.NaturalezaOrigen, NaturalezaDestino = s.NaturalezaDestino
    WHEN NOT MATCHED BY TARGET
        THEN INSERT (IdTipoTransaccionOrigen, Codigo, Nombre, RequiereDestino, NaturalezaOrigen, NaturalezaDestino)
             VALUES (s.IdTipoTransaccion, s.Codigo, s.Nombre, s.RequiereDestino, s.NaturalezaOrigen, s.NaturalezaDestino);

    /* ---- DimCuenta (depende de Cliente, Sucursal y Moneda) ---- */
    MERGE gold.DimCuenta AS t
    USING (
        SELECT c.IdCuenta, c.NumeroCuenta, dc.IdClienteDW, ds.IdSucursalDW, dm.IdMonedaDW,
               c.TipoCuenta, c.FechaApertura, c.Estado
        FROM silver.Cuenta c
        JOIN gold.DimMoneda        dm ON dm.IdMonedaOrigen = c.IdMoneda
        LEFT JOIN gold.DimCliente  dc ON dc.IdClienteOrigen = c.IdCliente
        LEFT JOIN gold.DimSucursal ds ON ds.CodigoSucursal  = c.CodigoSucursal
    ) AS s
    ON t.IdCuentaOrigen = s.IdCuenta
    WHEN MATCHED AND EXISTS (SELECT s.NumeroCuenta, s.IdClienteDW, s.IdSucursalDW, s.IdMonedaDW, s.TipoCuenta, s.FechaApertura, s.Estado
                             EXCEPT SELECT t.NumeroCuenta, t.IdClienteDW, t.IdSucursalDW, t.IdMonedaDW, t.TipoCuenta, t.FechaApertura, t.Estado)
        THEN UPDATE SET NumeroCuenta = s.NumeroCuenta, IdClienteDW = s.IdClienteDW, IdSucursalDW = s.IdSucursalDW,
                        IdMonedaDW = s.IdMonedaDW, TipoCuenta = s.TipoCuenta, FechaApertura = s.FechaApertura,
                        Estado = s.Estado
    WHEN NOT MATCHED BY TARGET
        THEN INSERT (IdCuentaOrigen, NumeroCuenta, IdClienteDW, IdSucursalDW, IdMonedaDW, TipoCuenta, FechaApertura, Estado)
             VALUES (s.IdCuenta, s.NumeroCuenta, s.IdClienteDW, s.IdSucursalDW, s.IdMonedaDW, s.TipoCuenta,
                     s.FechaApertura, s.Estado);
END;
GO

/* ---------------------------------------------------------------------
   3) HECHO 1 - FactTransaccion (INCREMENTAL)
      - Cada transaccion de Silver genera 1 movimiento en la cuenta origen
        (lado 'O'); las transferencias generan ademas 1 movimiento en la
        cuenta destino (lado 'D').
      - TipoMovimiento: NaturalezaOrigen para el lado O y
        NaturalezaDestino para el lado D (D = debito, C = credito).
      - Solo se insertan movimientos que aun no existen
        (llave IdRegistroOrigen + TipoMovimiento): re-ejecutar no duplica.
      - Se cargan transacciones de cualquier estado; los saldos solo
        consideran las aprobadas (Estado = 'A').
   --------------------------------------------------------------------- */
CREATE OR ALTER PROCEDURE gold.usp_CargarFactTransaccion
AS
BEGIN
    SET NOCOUNT ON;

    ;WITH Movimiento AS (
        SELECT t.*, tt.RequiereDestino,
               CAST('O' AS CHAR(1)) AS Lado,
               t.IdCuentaOrigen     AS IdCuentaAfectada,
               tt.NaturalezaOrigen  AS TipoMovimiento
        FROM silver.Transaccion t
        JOIN silver.TipoTransaccion tt ON tt.IdTipoTransaccion = t.IdTipoTransaccion
        UNION ALL
        SELECT t.*, tt.RequiereDestino,
               CAST('D' AS CHAR(1)),
               t.IdCuentaDestino,
               tt.NaturalezaDestino
        FROM silver.Transaccion t
        JOIN silver.TipoTransaccion tt ON tt.IdTipoTransaccion = t.IdTipoTransaccion
        WHERE tt.RequiereDestino = 1
    )
    INSERT INTO gold.FactTransaccion
        (IdFecha, IdCuentaDW, IdCuentaOrigenDW, IdCuentaDestinoDW, IdClienteDW, IdSucursalDW,
         IdTipoTransaccionDW, IdMonedaDW, IdRegistroOrigen, IdTransaccion, NumeroReferencia,
         TipoMovimiento, EsTransferencia, Estado, FechaTransaccion, MontoOriginal, TipoCambio, MontoCRC)
    SELECT df.IdFecha,
           ca.IdCuentaDW,
           co.IdCuentaDW,
           cd.IdCuentaDW,
           ca.IdClienteDW,            -- cliente propietario de la cuenta afectada
           ds.IdSucursalDW,
           dt.IdTipoTransaccionDW,
           dm.IdMonedaDW,
           m.IdRegistroOrigen,
           m.IdTransaccion,
           m.NumeroReferencia,
           m.TipoMovimiento,
           m.RequiereDestino,
           m.Estado,
           m.FechaTransaccion,
           m.Monto,
           m.TipoCambioCRC,
           m.MontoCRC
    FROM Movimiento m
    JOIN gold.DimFecha           df ON df.Fecha = CAST(m.FechaTransaccion AS DATE)
    JOIN gold.DimCuenta          ca ON ca.IdCuentaOrigen = m.IdCuentaAfectada
    JOIN gold.DimCuenta          co ON co.IdCuentaOrigen = m.IdCuentaOrigen
    LEFT JOIN gold.DimCuenta     cd ON cd.IdCuentaOrigen = m.IdCuentaDestino
    JOIN gold.DimSucursal        ds ON ds.CodigoSucursal = m.CodigoSucursal
    JOIN gold.DimTipoTransaccion dt ON dt.IdTipoTransaccionOrigen = m.IdTipoTransaccion
    JOIN gold.DimMoneda          dm ON dm.IdMonedaOrigen = m.IdMoneda
    WHERE NOT EXISTS (SELECT 1
                      FROM gold.FactTransaccion f
                      WHERE f.IdRegistroOrigen = m.IdRegistroOrigen
                        AND f.TipoMovimiento   = m.TipoMovimiento);
END;
GO
