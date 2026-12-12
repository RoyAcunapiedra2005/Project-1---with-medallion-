/* =====================================================================
   Script 03: Tablas de la capa SILVER
   ---------------------------------------------------------------------
   Silver guarda los datos LIMPIOS y VALIDOS:
     - tipos de datos correctos (fechas, numeros)
     - textos sin espacios sobrantes ni saltos de linea
     - una sola fila por llave (sin duplicados)
     - solo registros que cumplen las reglas de negocio
   Los registros que no cumplen las reglas simplemente no pasan a Silver
   (permanecen en Bronze). No se usan tablas de errores.
   ===================================================================== */
USE BFN_Medallion;
GO

DROP TABLE IF EXISTS silver.Transaccion;
DROP TABLE IF EXISTS silver.SaldoInicialCuenta;
DROP TABLE IF EXISTS silver.Cuenta;
DROP TABLE IF EXISTS silver.Cliente;
DROP TABLE IF EXISTS silver.Sucursal;
DROP TABLE IF EXISTS silver.TipoTransaccion;
DROP TABLE IF EXISTS silver.Moneda;
DROP TABLE IF EXISTS silver.TipoCambio;
GO

CREATE TABLE silver.Moneda (
    IdMoneda          INT           NOT NULL CONSTRAINT PK_sMoneda PRIMARY KEY,
    CodigoISO         CHAR(3)       NOT NULL,
    Nombre            VARCHAR(40)   NOT NULL,
    EsBase            BIT           NOT NULL,
    FechaActualizacion DATETIME2    NOT NULL CONSTRAINT DF_sMoneda_FA DEFAULT SYSDATETIME()
);
GO

CREATE TABLE silver.TipoTransaccion (
    IdTipoTransaccion INT           NOT NULL CONSTRAINT PK_sTipoTx PRIMARY KEY,
    Codigo            VARCHAR(20)   NOT NULL,
    Nombre            VARCHAR(50)   NOT NULL,
    RequiereDestino   BIT           NOT NULL,
    NaturalezaOrigen  CHAR(1)       NOT NULL,     -- D = debito, C = credito
    NaturalezaDestino CHAR(1)       NULL,
    FechaActualizacion DATETIME2    NOT NULL CONSTRAINT DF_sTipoTx_FA DEFAULT SYSDATETIME()
);
GO

CREATE TABLE silver.Sucursal (
    IdSucursal        INT           NOT NULL CONSTRAINT PK_sSucursal PRIMARY KEY,
    CodigoSucursal    VARCHAR(10)   NOT NULL CONSTRAINT UQ_sSucursal_Codigo UNIQUE,
    Nombre            VARCHAR(80)   NULL,
    Provincia         VARCHAR(40)   NULL,
    Canton            VARCHAR(40)   NULL,
    Estado            CHAR(1)       NULL,
    FechaActualizacion DATETIME2    NOT NULL CONSTRAINT DF_sSucursal_FA DEFAULT SYSDATETIME()
);
GO

CREATE TABLE silver.Cliente (
    IdCliente         INT           NOT NULL CONSTRAINT PK_sCliente PRIMARY KEY,
    Identificacion    VARCHAR(20)   NULL,
    Nombre            VARCHAR(60)   NULL,
    Apellido          VARCHAR(60)   NULL,
    NombreCompleto    VARCHAR(121)  NULL,
    Correo            VARCHAR(120)  NULL,
    Telefono          VARCHAR(20)   NULL,
    FechaNacimiento   DATE          NULL,
    FechaRegistro     DATETIME2     NULL,
    Estado            CHAR(1)       NULL,
    FechaActualizacion DATETIME2    NOT NULL CONSTRAINT DF_sCliente_FA DEFAULT SYSDATETIME()
);
GO

CREATE TABLE silver.Cuenta (
    IdCuenta          BIGINT        NOT NULL CONSTRAINT PK_sCuenta PRIMARY KEY,
    NumeroCuenta      VARCHAR(24)   NOT NULL,
    IdCliente         INT           NOT NULL,
    CodigoSucursal    VARCHAR(10)   NULL,
    IdMoneda          INT           NOT NULL,
    TipoCuenta        VARCHAR(20)   NULL,
    FechaApertura     DATE          NULL,
    Estado            CHAR(1)       NULL,
    FechaActualizacion DATETIME2    NOT NULL CONSTRAINT DF_sCuenta_FA DEFAULT SYSDATETIME()
);
GO

CREATE TABLE silver.SaldoInicialCuenta (
    IdCuenta          BIGINT        NOT NULL CONSTRAINT PK_sSaldoIni PRIMARY KEY,
    FechaSaldoInicial DATE          NOT NULL,
    SaldoInicial      DECIMAL(18,2) NOT NULL,
    IdMoneda          INT           NOT NULL,
    FechaActualizacion DATETIME2    NOT NULL CONSTRAINT DF_sSaldoIni_FA DEFAULT SYSDATETIME()
);
GO

CREATE TABLE silver.TipoCambio (
    FechaTipoCambio   DATE          NOT NULL,
    CodigoMoneda      CHAR(3)       NOT NULL,
    TipoCambioCRC     DECIMAL(18,4) NOT NULL,
    Fuente            VARCHAR(60)   NULL,
    Referencia        VARCHAR(60)   NULL,
    FechaActualizacion DATETIME2    NOT NULL CONSTRAINT DF_sTC_FA DEFAULT SYSDATETIME(),
    CONSTRAINT PK_sTipoCambio PRIMARY KEY (CodigoMoneda, FechaTipoCambio)
);
GO

/* Transacciones validas, con la fecha ya convertida y el equivalente en
   colones calculado (tipo de cambio vigente a la fecha de la transaccion). */
CREATE TABLE silver.Transaccion (
    IdRegistroOrigen  BIGINT        NOT NULL CONSTRAINT PK_sTransaccion PRIMARY KEY,
    IdTransaccion     BIGINT        NOT NULL CONSTRAINT UQ_sTransaccion_IdTx UNIQUE,
    IdCuentaOrigen    BIGINT        NOT NULL,
    IdCuentaDestino   BIGINT        NULL,
    CodigoSucursal    VARCHAR(10)   NOT NULL,
    IdTipoTransaccion INT           NOT NULL,
    IdMoneda          INT           NOT NULL,
    FechaTransaccion  DATETIME2(0)  NOT NULL,
    FechaRegistro     DATETIME2     NULL,
    Monto             DECIMAL(18,2) NOT NULL,
    Descripcion       VARCHAR(200)  NULL,
    NumeroReferencia  VARCHAR(40)   NULL,
    Estado            CHAR(1)       NOT NULL,
    TipoCambioCRC     DECIMAL(18,4) NOT NULL,
    MontoCRC          DECIMAL(18,2) NOT NULL,
    FechaProceso      DATETIME2     NOT NULL CONSTRAINT DF_sTx_FP DEFAULT SYSDATETIME()
);
GO

PRINT 'Tablas Silver creadas.';
GO
