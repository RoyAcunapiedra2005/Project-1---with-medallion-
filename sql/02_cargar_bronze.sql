/* =====================================================================
   Script 02: Procedimientos de carga a BRONZE
   ---------------------------------------------------------------------
   bronze.usp_CargarCatalogos     -> Cliente, Cuenta, Moneda, TipoTransaccion,
                                     SaldoInicialCuenta (copia completa)
   bronze.usp_CargarArchivos      -> 02_TipoCambio.csv y 03_Sucursales.csv
                                     (BULK INSERT, copia completa)
   bronze.usp_CargarTransacciones -> Transaccion (INCREMENTAL)
   bronze.usp_CargarBronze        -> ejecuta los tres anteriores

   Estrategia:
     - Catalogos y archivos son pequenos y el origen siempre trae la foto
       completa: se vacian y se vuelven a copiar (TRUNCATE + INSERT).
     - Transacciones: solo se copian las filas cuyo IdRegistroOrigen es
       mayor al ultimo que ya existe en Bronze (marca de agua). Ejecutar
       varias veces NO duplica filas.

   IMPORTANTE: BULK INSERT lee el archivo desde el SERVICIO de SQL Server.
   Copie los CSV a una carpeta como C:\SQLData\BFN\ y de permiso de
   lectura a la cuenta del servicio (ej. NT Service\MSSQLSERVER).
   El Excel de sucursales se usa exportado a CSV (03_Sucursales.csv),
   porque BULK INSERT no lee archivos .xlsx.
   ===================================================================== */
USE BFN_Medallion;
GO

/* ---------------------------------------------------------------------
   1) Catalogos desde BFN_Operacional (copia completa)
   --------------------------------------------------------------------- */
CREATE OR ALTER PROCEDURE bronze.usp_CargarCatalogos
AS
BEGIN
    SET NOCOUNT ON;

    TRUNCATE TABLE bronze.Cliente;
    INSERT INTO bronze.Cliente (IdCliente, Identificacion, Nombre, Apellido, Correo, Telefono,
                                FechaNacimiento, FechaRegistro, Estado)
    SELECT IdCliente, Identificacion, Nombre, Apellido, Correo, Telefono,
           FechaNacimiento, FechaRegistro, Estado
    FROM BFN_Operacional.dbo.Cliente;

    TRUNCATE TABLE bronze.Cuenta;
    INSERT INTO bronze.Cuenta (IdCuenta, NumeroCuenta, IdCliente, CodigoSucursal, IdMoneda,
                               TipoCuenta, FechaApertura, Estado)
    SELECT IdCuenta, NumeroCuenta, IdCliente, CodigoSucursal, IdMoneda,
           TipoCuenta, FechaApertura, Estado
    FROM BFN_Operacional.dbo.Cuenta;

    TRUNCATE TABLE bronze.Moneda;
    INSERT INTO bronze.Moneda (IdMoneda, CodigoISO, Nombre, EsBase)
    SELECT IdMoneda, CodigoISO, Nombre, EsBase
    FROM BFN_Operacional.dbo.Moneda;

    TRUNCATE TABLE bronze.TipoTransaccion;
    INSERT INTO bronze.TipoTransaccion (IdTipoTransaccion, Codigo, Nombre, RequiereDestino,
                                        NaturalezaOrigen, NaturalezaDestino)
    SELECT IdTipoTransaccion, Codigo, Nombre, RequiereDestino, NaturalezaOrigen, NaturalezaDestino
    FROM BFN_Operacional.dbo.TipoTransaccion;

    TRUNCATE TABLE bronze.SaldoInicialCuenta;
    INSERT INTO bronze.SaldoInicialCuenta (IdSaldoInicial, IdCuenta, FechaSaldoInicial, SaldoInicial, IdMoneda)
    SELECT IdSaldoInicial, IdCuenta, FechaSaldoInicial, SaldoInicial, IdMoneda
    FROM BFN_Operacional.dbo.SaldoInicialCuenta;
END;
GO

/* ---------------------------------------------------------------------
   2) Archivos planos (BULK INSERT). Se aterriza en una tabla temporal
      con solo las columnas del archivo y luego se copia a Bronze.
   --------------------------------------------------------------------- */
CREATE OR ALTER PROCEDURE bronze.usp_CargarArchivos
    @RutaArchivos NVARCHAR(260) = N'C:\SQLData\BFN\'
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Sql NVARCHAR(MAX);
    DECLARE @Ruta NVARCHAR(260) = REPLACE(@RutaArchivos, N'''', N'''''');

    /* --- 02_TipoCambio.csv (separador ;) --- */
    CREATE TABLE #TipoCambio (
        FechaTipoCambio VARCHAR(50), CodigoMoneda VARCHAR(50), TipoCambioCRC VARCHAR(50),
        Fuente VARCHAR(100), Referencia VARCHAR(100)
    );

    SET @Sql = N'BULK INSERT #TipoCambio FROM ''' + @Ruta + N'02_TipoCambio.csv''
                 WITH (FIRSTROW = 2, FIELDTERMINATOR = '';'', ROWTERMINATOR = ''0x0a'',
                       CODEPAGE = ''65001'', TABLOCK);';
    EXEC sys.sp_executesql @Sql;

    TRUNCATE TABLE bronze.TipoCambio;
    INSERT INTO bronze.TipoCambio (FechaTipoCambio, CodigoMoneda, TipoCambioCRC, Fuente, Referencia)
    SELECT FechaTipoCambio, CodigoMoneda, TipoCambioCRC, Fuente, Referencia
    FROM #TipoCambio;

    /* --- 03_Sucursales.csv (Excel exportado a CSV, separador ;) --- */
    CREATE TABLE #Sucursal (
        IdSucursal VARCHAR(50), CodigoSucursal VARCHAR(50), Nombre VARCHAR(150),
        Provincia VARCHAR(100), Canton VARCHAR(100), Estado VARCHAR(50)
    );

    SET @Sql = N'BULK INSERT #Sucursal FROM ''' + @Ruta + N'03_Sucursales.csv''
                 WITH (FIRSTROW = 2, FIELDTERMINATOR = '';'', ROWTERMINATOR = ''0x0a'',
                       CODEPAGE = ''65001'', TABLOCK);';
    EXEC sys.sp_executesql @Sql;

    TRUNCATE TABLE bronze.Sucursal;
    INSERT INTO bronze.Sucursal (IdSucursal, CodigoSucursal, Nombre, Provincia, Canton, Estado)
    SELECT IdSucursal, CodigoSucursal, Nombre, Provincia, Canton, Estado
    FROM #Sucursal;
END;
GO

/* ---------------------------------------------------------------------
   3) Transacciones: carga INCREMENTAL por marca de agua
      Marca de agua = MAX(IdRegistroOrigen) ya guardado en Bronze.
   --------------------------------------------------------------------- */
CREATE OR ALTER PROCEDURE bronze.usp_CargarTransacciones
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @UltimoId BIGINT = (SELECT ISNULL(MAX(IdRegistroOrigen), 0) FROM bronze.Transaccion);

    INSERT INTO bronze.Transaccion (IdRegistroOrigen, IdTransaccion, IdCuentaOrigen, IdCuentaDestino,
                                    CodigoSucursal, IdTipoTransaccion, IdMoneda, FechaTransaccion,
                                    FechaRegistro, Monto, Descripcion, NumeroReferencia, Estado)
    SELECT IdRegistroOrigen, IdTransaccion, IdCuentaOrigen, IdCuentaDestino,
           CodigoSucursal, IdTipoTransaccion, IdMoneda, FechaTransaccion,
           FechaRegistro, Monto, Descripcion, NumeroReferencia, Estado
    FROM BFN_Operacional.dbo.Transaccion
    WHERE IdRegistroOrigen > @UltimoId;
END;
GO

/* ---------------------------------------------------------------------
   4) Orquestador de la capa Bronze
   --------------------------------------------------------------------- */
CREATE OR ALTER PROCEDURE bronze.usp_CargarBronze
    @RutaArchivos NVARCHAR(260) = N'C:\SQLData\BFN\'
AS
BEGIN
    SET NOCOUNT ON;
    EXEC bronze.usp_CargarCatalogos;
    EXEC bronze.usp_CargarArchivos @RutaArchivos = @RutaArchivos;
    EXEC bronze.usp_CargarTransacciones;
END;
GO

/* Prueba individual (opcional):
   EXEC bronze.usp_CargarBronze @RutaArchivos = N'C:\SQLData\BFN\';
   SELECT COUNT(*) FROM bronze.Transaccion;
*/
