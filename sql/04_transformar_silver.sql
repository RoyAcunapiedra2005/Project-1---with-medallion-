/* =====================================================================
   Script 04: Procedimientos de transformacion Bronze -> SILVER
   ---------------------------------------------------------------------
   silver.fn_LimpiarTexto          -> quita BOM, CR/LF, TAB y espacios
   silver.usp_CargarCatalogos      -> Moneda, TipoTransaccion, Sucursal,
                                      Cliente, Cuenta, SaldoInicialCuenta
   silver.usp_CargarTipoCambio     -> TipoCambio (texto -> fecha/decimal)
   silver.usp_CargarTransacciones  -> Transaccion (INCREMENTAL + reglas)
   silver.usp_CargarSilver         -> ejecuta los anteriores en orden

   Estrategia:
     - Catalogos y tipo de cambio: MERGE (inserta nuevos y actualiza los
       que cambiaron). Re-ejecutar no duplica nada.
     - Transacciones: solo se procesan las filas de Bronze que todavia no
       estan en Silver. Las que no cumplen las reglas no se insertan.
   ===================================================================== */
USE BFN_Medallion;
GO

/* ---------------------------------------------------------------------
   Funcion de limpieza de texto
   --------------------------------------------------------------------- */
CREATE OR ALTER FUNCTION silver.fn_LimpiarTexto (@Texto NVARCHAR(500))
RETURNS NVARCHAR(500)
AS
BEGIN
    DECLARE @T NVARCHAR(500) = @Texto;
    SET @T = REPLACE(@T, NCHAR(65279), N'');  -- BOM UTF-8
    SET @T = REPLACE(@T, NCHAR(13), N'');     -- CR (fin de linea Windows)
    SET @T = REPLACE(@T, NCHAR(10), N'');     -- LF
    SET @T = REPLACE(@T, NCHAR(9),  N' ');    -- TAB
    SET @T = REPLACE(@T, NCHAR(160), N' ');   -- espacio no separable
    WHILE CHARINDEX(N'  ', @T) > 0
        SET @T = REPLACE(@T, N'  ', N' ');    -- espacios dobles
    RETURN NULLIF(LTRIM(RTRIM(@T)), N'');
END;
GO

/* ---------------------------------------------------------------------
   1) Catalogos (MERGE = insertar nuevos + actualizar cambios)
      "EXISTS (SELECT origen EXCEPT SELECT destino)" detecta cambios
      comparando tambien los NULL correctamente.
   --------------------------------------------------------------------- */
CREATE OR ALTER PROCEDURE silver.usp_CargarCatalogos
AS
BEGIN
    SET NOCOUNT ON;

    /* ---- Moneda ---- */
    MERGE silver.Moneda AS t
    USING (
        SELECT IdMoneda,
               UPPER(silver.fn_LimpiarTexto(CodigoISO)) AS CodigoISO,
               silver.fn_LimpiarTexto(Nombre)           AS Nombre,
               ISNULL(EsBase, 0)                        AS EsBase
        FROM (SELECT *, ROW_NUMBER() OVER (PARTITION BY IdMoneda ORDER BY IdMoneda) AS rn
              FROM bronze.Moneda) b
        WHERE rn = 1 AND IdMoneda IS NOT NULL AND NULLIF(LTRIM(RTRIM(CodigoISO)), '') IS NOT NULL
    ) AS s
    ON t.IdMoneda = s.IdMoneda
    WHEN MATCHED AND EXISTS (SELECT s.CodigoISO, s.Nombre, s.EsBase
                             EXCEPT SELECT t.CodigoISO, t.Nombre, t.EsBase)
        THEN UPDATE SET CodigoISO = s.CodigoISO, Nombre = s.Nombre, EsBase = s.EsBase,
                        FechaActualizacion = SYSDATETIME()
    WHEN NOT MATCHED BY TARGET
        THEN INSERT (IdMoneda, CodigoISO, Nombre, EsBase)
             VALUES (s.IdMoneda, s.CodigoISO, s.Nombre, s.EsBase);

    /* ---- TipoTransaccion ---- */
    MERGE silver.TipoTransaccion AS t
    USING (
        SELECT IdTipoTransaccion,
               UPPER(silver.fn_LimpiarTexto(Codigo))       AS Codigo,
               silver.fn_LimpiarTexto(Nombre)              AS Nombre,
               ISNULL(RequiereDestino, 0)                  AS RequiereDestino,
               UPPER(NaturalezaOrigen)                     AS NaturalezaOrigen,
               UPPER(NULLIF(LTRIM(NaturalezaDestino), '')) AS NaturalezaDestino
        FROM (SELECT *, ROW_NUMBER() OVER (PARTITION BY IdTipoTransaccion ORDER BY IdTipoTransaccion) AS rn
              FROM bronze.TipoTransaccion) b
        WHERE rn = 1 AND IdTipoTransaccion IS NOT NULL AND NaturalezaOrigen IN ('D','C')
    ) AS s
    ON t.IdTipoTransaccion = s.IdTipoTransaccion
    WHEN MATCHED AND EXISTS (SELECT s.Codigo, s.Nombre, s.RequiereDestino, s.NaturalezaOrigen, s.NaturalezaDestino
                             EXCEPT SELECT t.Codigo, t.Nombre, t.RequiereDestino, t.NaturalezaOrigen, t.NaturalezaDestino)
        THEN UPDATE SET Codigo = s.Codigo, Nombre = s.Nombre, RequiereDestino = s.RequiereDestino,
                        NaturalezaOrigen = s.NaturalezaOrigen, NaturalezaDestino = s.NaturalezaDestino,
                        FechaActualizacion = SYSDATETIME()
    WHEN NOT MATCHED BY TARGET
        THEN INSERT (IdTipoTransaccion, Codigo, Nombre, RequiereDestino, NaturalezaOrigen, NaturalezaDestino)
             VALUES (s.IdTipoTransaccion, s.Codigo, s.Nombre, s.RequiereDestino, s.NaturalezaOrigen, s.NaturalezaDestino);

    /* ---- Sucursal (viene del CSV: todo es texto) ---- */
    MERGE silver.Sucursal AS t
    USING (
        SELECT IdSucursal, CodigoSucursal, Nombre, Provincia, Canton, Estado
        FROM (
            SELECT TRY_CONVERT(INT, silver.fn_LimpiarTexto(IdSucursal))       AS IdSucursal,
                   UPPER(silver.fn_LimpiarTexto(CodigoSucursal))              AS CodigoSucursal,
                   silver.fn_LimpiarTexto(Nombre)                             AS Nombre,
                   silver.fn_LimpiarTexto(Provincia)                          AS Provincia,
                   silver.fn_LimpiarTexto(Canton)                             AS Canton,
                   UPPER(LEFT(silver.fn_LimpiarTexto(Estado), 1))             AS Estado
            FROM bronze.Sucursal
        ) x
        WHERE IdSucursal IS NOT NULL AND CodigoSucursal IS NOT NULL
          AND NOT EXISTS (   -- descarta codigos repetidos en el archivo
                SELECT 1 FROM bronze.Sucursal b2
                WHERE UPPER(silver.fn_LimpiarTexto(b2.CodigoSucursal)) = x.CodigoSucursal
                  AND TRY_CONVERT(INT, silver.fn_LimpiarTexto(b2.IdSucursal)) < x.IdSucursal)
    ) AS s
    ON t.IdSucursal = s.IdSucursal
    WHEN MATCHED AND EXISTS (SELECT s.CodigoSucursal, s.Nombre, s.Provincia, s.Canton, s.Estado
                             EXCEPT SELECT t.CodigoSucursal, t.Nombre, t.Provincia, t.Canton, t.Estado)
        THEN UPDATE SET CodigoSucursal = s.CodigoSucursal, Nombre = s.Nombre, Provincia = s.Provincia,
                        Canton = s.Canton, Estado = s.Estado, FechaActualizacion = SYSDATETIME()
    WHEN NOT MATCHED BY TARGET
        THEN INSERT (IdSucursal, CodigoSucursal, Nombre, Provincia, Canton, Estado)
             VALUES (s.IdSucursal, s.CodigoSucursal, s.Nombre, s.Provincia, s.Canton, s.Estado);

    /* ---- Cliente ---- */
    MERGE silver.Cliente AS t
    USING (
        SELECT IdCliente,
               silver.fn_LimpiarTexto(Identificacion)  AS Identificacion,
               silver.fn_LimpiarTexto(Nombre)          AS Nombre,
               silver.fn_LimpiarTexto(Apellido)        AS Apellido,
               silver.fn_LimpiarTexto(CONCAT(Nombre, ' ', Apellido)) AS NombreCompleto,
               LOWER(silver.fn_LimpiarTexto(Correo))   AS Correo,
               silver.fn_LimpiarTexto(Telefono)        AS Telefono,
               FechaNacimiento, FechaRegistro,
               UPPER(Estado)                           AS Estado
        FROM (SELECT *, ROW_NUMBER() OVER (PARTITION BY IdCliente ORDER BY FechaRegistro DESC) AS rn
              FROM bronze.Cliente) b
        WHERE rn = 1 AND IdCliente IS NOT NULL
    ) AS s
    ON t.IdCliente = s.IdCliente
    WHEN MATCHED AND EXISTS (SELECT s.Identificacion, s.Nombre, s.Apellido, s.Correo, s.Telefono,
                                    s.FechaNacimiento, s.FechaRegistro, s.Estado
                             EXCEPT SELECT t.Identificacion, t.Nombre, t.Apellido, t.Correo, t.Telefono,
                                    t.FechaNacimiento, t.FechaRegistro, t.Estado)
        THEN UPDATE SET Identificacion = s.Identificacion, Nombre = s.Nombre, Apellido = s.Apellido,
                        NombreCompleto = s.NombreCompleto, Correo = s.Correo, Telefono = s.Telefono,
                        FechaNacimiento = s.FechaNacimiento, FechaRegistro = s.FechaRegistro,
                        Estado = s.Estado, FechaActualizacion = SYSDATETIME()
    WHEN NOT MATCHED BY TARGET
        THEN INSERT (IdCliente, Identificacion, Nombre, Apellido, NombreCompleto, Correo, Telefono,
                     FechaNacimiento, FechaRegistro, Estado)
             VALUES (s.IdCliente, s.Identificacion, s.Nombre, s.Apellido, s.NombreCompleto, s.Correo,
                     s.Telefono, s.FechaNacimiento, s.FechaRegistro, s.Estado);

    /* ---- Cuenta (debe tener cliente y moneda validos) ---- */
    MERGE silver.Cuenta AS t
    USING (
        SELECT b.IdCuenta,
               silver.fn_LimpiarTexto(b.NumeroCuenta)          AS NumeroCuenta,
               b.IdCliente,
               UPPER(silver.fn_LimpiarTexto(b.CodigoSucursal)) AS CodigoSucursal,
               b.IdMoneda,
               silver.fn_LimpiarTexto(b.TipoCuenta)            AS TipoCuenta,
               b.FechaApertura,
               UPPER(b.Estado)                                 AS Estado
        FROM (SELECT *, ROW_NUMBER() OVER (PARTITION BY IdCuenta ORDER BY FechaApertura) AS rn
              FROM bronze.Cuenta) b
        WHERE b.rn = 1 AND b.IdCuenta IS NOT NULL
          AND EXISTS (SELECT 1 FROM silver.Cliente c WHERE c.IdCliente = b.IdCliente)
          AND EXISTS (SELECT 1 FROM silver.Moneda  m WHERE m.IdMoneda  = b.IdMoneda)
    ) AS s
    ON t.IdCuenta = s.IdCuenta
    WHEN MATCHED AND EXISTS (SELECT s.NumeroCuenta, s.IdCliente, s.CodigoSucursal, s.IdMoneda,
                                    s.TipoCuenta, s.FechaApertura, s.Estado
                             EXCEPT SELECT t.NumeroCuenta, t.IdCliente, t.CodigoSucursal, t.IdMoneda,
                                    t.TipoCuenta, t.FechaApertura, t.Estado)
        THEN UPDATE SET NumeroCuenta = s.NumeroCuenta, IdCliente = s.IdCliente, CodigoSucursal = s.CodigoSucursal,
                        IdMoneda = s.IdMoneda, TipoCuenta = s.TipoCuenta, FechaApertura = s.FechaApertura,
                        Estado = s.Estado, FechaActualizacion = SYSDATETIME()
    WHEN NOT MATCHED BY TARGET
        THEN INSERT (IdCuenta, NumeroCuenta, IdCliente, CodigoSucursal, IdMoneda, TipoCuenta, FechaApertura, Estado)
             VALUES (s.IdCuenta, s.NumeroCuenta, s.IdCliente, s.CodigoSucursal, s.IdMoneda, s.TipoCuenta,
                     s.FechaApertura, s.Estado);

    /* ---- SaldoInicialCuenta (uno por cuenta: el mas antiguo) ---- */
    MERGE silver.SaldoInicialCuenta AS t
    USING (
        SELECT b.IdCuenta, b.FechaSaldoInicial, b.SaldoInicial, b.IdMoneda
        FROM (SELECT *, ROW_NUMBER() OVER (PARTITION BY IdCuenta ORDER BY FechaSaldoInicial, IdSaldoInicial) AS rn
              FROM bronze.SaldoInicialCuenta) b
        WHERE b.rn = 1 AND b.FechaSaldoInicial IS NOT NULL AND b.SaldoInicial IS NOT NULL
          AND EXISTS (SELECT 1 FROM silver.Cuenta c WHERE c.IdCuenta = b.IdCuenta)
    ) AS s
    ON t.IdCuenta = s.IdCuenta
    WHEN MATCHED AND EXISTS (SELECT s.FechaSaldoInicial, s.SaldoInicial, s.IdMoneda
                             EXCEPT SELECT t.FechaSaldoInicial, t.SaldoInicial, t.IdMoneda)
        THEN UPDATE SET FechaSaldoInicial = s.FechaSaldoInicial, SaldoInicial = s.SaldoInicial,
                        IdMoneda = s.IdMoneda, FechaActualizacion = SYSDATETIME()
    WHEN NOT MATCHED BY TARGET
        THEN INSERT (IdCuenta, FechaSaldoInicial, SaldoInicial, IdMoneda)
             VALUES (s.IdCuenta, s.FechaSaldoInicial, s.SaldoInicial, s.IdMoneda);
END;
GO


/* ---------------------------------------------------------------------
   2) Tipo de cambio (texto del CSV -> DATE / DECIMAL)
      Una fila por (moneda, fecha). Se descartan fechas o montos invalidos.
   --------------------------------------------------------------------- */
CREATE OR ALTER PROCEDURE silver.usp_CargarTipoCambio
AS
BEGIN
    SET NOCOUNT ON;

    MERGE silver.TipoCambio AS t
    USING (
        SELECT FechaTipoCambio, CodigoMoneda, TipoCambioCRC, Fuente, Referencia
        FROM (
            SELECT x.*,
                   ROW_NUMBER() OVER (PARTITION BY x.CodigoMoneda, x.FechaTipoCambio
                                      ORDER BY x.FechaIngesta DESC) AS rn
            FROM (
                SELECT TRY_CONVERT(DATE, silver.fn_LimpiarTexto(FechaTipoCambio), 23)    AS FechaTipoCambio,
                       UPPER(silver.fn_LimpiarTexto(CodigoMoneda))                       AS CodigoMoneda,
                       TRY_CONVERT(DECIMAL(18,4), silver.fn_LimpiarTexto(TipoCambioCRC)) AS TipoCambioCRC,
                       silver.fn_LimpiarTexto(Fuente)                                    AS Fuente,
                       silver.fn_LimpiarTexto(Referencia)                                AS Referencia,
                       FechaIngesta
                FROM bronze.TipoCambio
            ) x
            WHERE x.FechaTipoCambio IS NOT NULL
              AND LEN(x.CodigoMoneda) = 3
              AND x.TipoCambioCRC > 0
        ) d
        WHERE d.rn = 1
    ) AS s
    ON t.CodigoMoneda = s.CodigoMoneda AND t.FechaTipoCambio = s.FechaTipoCambio
    WHEN MATCHED AND EXISTS (SELECT s.TipoCambioCRC, s.Fuente, s.Referencia
                             EXCEPT SELECT t.TipoCambioCRC, t.Fuente, t.Referencia)
        THEN UPDATE SET TipoCambioCRC = s.TipoCambioCRC, Fuente = s.Fuente, Referencia = s.Referencia,
                        FechaActualizacion = SYSDATETIME()
    WHEN NOT MATCHED BY TARGET
        THEN INSERT (FechaTipoCambio, CodigoMoneda, TipoCambioCRC, Fuente, Referencia)
             VALUES (s.FechaTipoCambio, s.CodigoMoneda, s.TipoCambioCRC, s.Fuente, s.Referencia);
END;
GO

/* ---------------------------------------------------------------------
   3) Transacciones: INCREMENTAL + reglas de negocio
      Se procesan solo las filas de Bronze cuyo IdRegistroOrigen aun no
      existe en Silver. Una fila pasa a Silver solo si cumple TODAS las
      reglas; si no, se queda en Bronze (se vuelve a evaluar en la
      siguiente ejecucion, por ejemplo si luego llega su tipo de cambio).

      Reglas:
        R1  FechaTransaccion valida (aaaa-mm-dd, dd/mm/aaaa o mm-dd-aaaa)
            y no futura
        R2  Monto > 0 y Estado informado
        R3  Tipo de transaccion y moneda existen
        R4  Cuenta origen existe y es de la misma moneda de la transaccion
        R5  Transferencias: cuenta destino existe, es distinta a la origen
            y es de la misma moneda
        R6  Sucursal existe
        R7  Existe tipo de cambio a la fecha (CRC = 1)
        R8  Sin duplicados: IdTransaccion y NumeroReferencia unicos
            (se conserva el registro mas antiguo)
   --------------------------------------------------------------------- */
CREATE OR ALTER PROCEDURE silver.usp_CargarTransacciones
AS
BEGIN
    SET NOCOUNT ON;

    DROP TABLE IF EXISTS #Candidata;

    /* Paso A: filas nuevas de Bronze, limpias y con tipos convertidos */
    SELECT b.IdRegistroOrigen, b.IdTransaccion, b.IdCuentaOrigen, b.IdCuentaDestino,
           UPPER(silver.fn_LimpiarTexto(b.CodigoSucursal)) AS CodigoSucursal,
           b.IdTipoTransaccion, b.IdMoneda,
           f.FechaTransaccion,
           b.FechaRegistro, b.Monto,
           silver.fn_LimpiarTexto(b.Descripcion)            AS Descripcion,
           silver.fn_LimpiarTexto(b.NumeroReferencia)       AS NumeroReferencia,
           UPPER(b.Estado)                                  AS Estado,
           tc.TipoCambioCRC
    INTO #Candidata
    FROM bronze.Transaccion b
    CROSS APPLY (   -- formatos fijos: no depende del idioma del servidor
        SELECT CAST(COALESCE(TRY_CONVERT(DATETIME2, silver.fn_LimpiarTexto(b.FechaTransaccion), 121),  -- aaaa-mm-dd hh:mi:ss
                             TRY_CONVERT(DATETIME2, silver.fn_LimpiarTexto(b.FechaTransaccion), 103),  -- dd/mm/aaaa
                             TRY_CONVERT(DATETIME2, silver.fn_LimpiarTexto(b.FechaTransaccion), 110))  -- mm-dd-aaaa
                    AS DATETIME2(0)) AS FechaTransaccion
    ) f
    LEFT JOIN silver.Moneda m ON m.IdMoneda = b.IdMoneda
    OUTER APPLY (   -- tipo de cambio vigente: el ultimo publicado a la fecha
        SELECT CASE WHEN m.EsBase = 1 THEN CAST(1 AS DECIMAL(18,4))
                    ELSE (SELECT TOP (1) t.TipoCambioCRC
                          FROM silver.TipoCambio t
                          WHERE t.CodigoMoneda = m.CodigoISO
                            AND t.FechaTipoCambio <= CAST(f.FechaTransaccion AS DATE)
                          ORDER BY t.FechaTipoCambio DESC)
               END AS TipoCambioCRC
    ) tc
    WHERE b.IdRegistroOrigen IS NOT NULL
      AND NOT EXISTS (SELECT 1 FROM silver.Transaccion s WHERE s.IdRegistroOrigen = b.IdRegistroOrigen);

    /* Paso B: aplicar reglas y eliminar duplicados; insertar validas */
    ;WITH Validas AS (
        SELECT c.*
        FROM #Candidata c
        JOIN silver.TipoTransaccion tt ON tt.IdTipoTransaccion = c.IdTipoTransaccion            -- R3
        JOIN silver.Cuenta co          ON co.IdCuenta = c.IdCuentaOrigen                         -- R4
                                      AND co.IdMoneda = c.IdMoneda
        LEFT JOIN silver.Cuenta cd     ON cd.IdCuenta = c.IdCuentaDestino
        WHERE c.FechaTransaccion IS NOT NULL                                                     -- R1
          AND c.FechaTransaccion <= SYSDATETIME()
          AND c.Monto > 0                                                                        -- R2
          AND c.Estado IS NOT NULL
          AND c.IdTransaccion IS NOT NULL
          AND (tt.RequiereDestino = 0                                                            -- R5
               OR (cd.IdCuenta IS NOT NULL AND cd.IdCuenta <> co.IdCuenta AND cd.IdMoneda = c.IdMoneda))
          AND EXISTS (SELECT 1 FROM silver.Sucursal su WHERE su.CodigoSucursal = c.CodigoSucursal) -- R6
          AND c.TipoCambioCRC IS NOT NULL                                                        -- R7
    ),
    SinDuplicados AS (                                                                           -- R8
        SELECT v.*,
               ROW_NUMBER() OVER (PARTITION BY v.IdTransaccion    ORDER BY v.FechaRegistro, v.IdRegistroOrigen) AS rnTx,
               ROW_NUMBER() OVER (PARTITION BY v.NumeroReferencia ORDER BY v.FechaRegistro, v.IdRegistroOrigen) AS rnRef
        FROM Validas v
        WHERE NOT EXISTS (SELECT 1 FROM silver.Transaccion s WHERE s.IdTransaccion = v.IdTransaccion)
          AND NOT EXISTS (SELECT 1 FROM silver.Transaccion s WHERE s.NumeroReferencia = v.NumeroReferencia)
    )
    INSERT INTO silver.Transaccion
        (IdRegistroOrigen, IdTransaccion, IdCuentaOrigen, IdCuentaDestino, CodigoSucursal,
         IdTipoTransaccion, IdMoneda, FechaTransaccion, FechaRegistro, Monto, Descripcion,
         NumeroReferencia, Estado, TipoCambioCRC, MontoCRC)
    SELECT d.IdRegistroOrigen, d.IdTransaccion, d.IdCuentaOrigen,
           CASE WHEN tt.RequiereDestino = 1 THEN d.IdCuentaDestino END,
           d.CodigoSucursal, d.IdTipoTransaccion, d.IdMoneda, d.FechaTransaccion, d.FechaRegistro,
           d.Monto, d.Descripcion, d.NumeroReferencia, d.Estado,
           d.TipoCambioCRC, ROUND(d.Monto * d.TipoCambioCRC, 2)
    FROM SinDuplicados d
    JOIN silver.TipoTransaccion tt ON tt.IdTipoTransaccion = d.IdTipoTransaccion
    WHERE d.rnTx = 1
      AND (d.NumeroReferencia IS NULL OR d.rnRef = 1);
END;
GO

/* ---------------------------------------------------------------------
   4) Orquestador de la capa Silver
      Orden: catalogos y tipo de cambio antes que transacciones.
   --------------------------------------------------------------------- */
CREATE OR ALTER PROCEDURE silver.usp_CargarSilver
AS
BEGIN
    SET NOCOUNT ON;
    EXEC silver.usp_CargarCatalogos;
    EXEC silver.usp_CargarTipoCambio;
    EXEC silver.usp_CargarTransacciones;
END;
GO

/* Prueba individual (opcional):
   EXEC silver.usp_CargarSilver;
   SELECT COUNT(*) FROM silver.Transaccion;
*/
