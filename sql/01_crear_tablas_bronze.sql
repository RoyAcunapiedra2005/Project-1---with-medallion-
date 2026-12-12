/* =====================================================================
   Script 01: Tablas de la capa BRONZE
   ---------------------------------------------------------------------
   Bronze guarda los datos TAL COMO LLEGAN de la fuente:
     - Tablas de BFN_Operacional: mismas columnas y tipos que el origen.
     - Archivos CSV: todas las columnas como texto (sin convertir nada).
   Cada fila lleva FechaIngesta (cuando entro a Bronze).
   En Bronze no se limpia, no se valida y no se descarta nada.
   ===================================================================== */
USE BFN_Medallion;
GO

DROP TABLE IF EXISTS bronze.Cliente;
DROP TABLE IF EXISTS bronze.Cuenta;
DROP TABLE IF EXISTS bronze.Moneda;
DROP TABLE IF EXISTS bronze.TipoTransaccion;
DROP TABLE IF EXISTS bronze.SaldoInicialCuenta;
DROP TABLE IF EXISTS bronze.Transaccion;
DROP TABLE IF EXISTS bronze.TipoCambio;
DROP TABLE IF EXISTS bronze.Sucursal;
GO

/* ---------- Fuente: BFN_Operacional (SQL Server) ---------- */

CREATE TABLE bronze.Cliente (
    IdCliente        INT,
    Identificacion   VARCHAR(20),
    Nombre           VARCHAR(60),
    Apellido         VARCHAR(60),
    Correo           VARCHAR(120),
    Telefono         VARCHAR(20),
    FechaNacimiento  DATE,
    FechaRegistro    DATETIME2,
    Estado           CHAR(1),
    FechaIngesta     DATETIME2 NOT NULL CONSTRAINT DF_bCliente_FI DEFAULT SYSDATETIME()
);
GO

CREATE TABLE bronze.Cuenta (
    IdCuenta         BIGINT,
    NumeroCuenta     VARCHAR(24),
    IdCliente        INT,
    CodigoSucursal   VARCHAR(10),
    IdMoneda         INT,
    TipoCuenta       VARCHAR(20),
    FechaApertura    DATE,
    Estado           CHAR(1),
    FechaIngesta     DATETIME2 NOT NULL CONSTRAINT DF_bCuenta_FI DEFAULT SYSDATETIME()
);
GO

CREATE TABLE bronze.Moneda (
    IdMoneda         INT,
    CodigoISO        CHAR(3),
    Nombre           VARCHAR(40),
    EsBase           BIT,
    FechaIngesta     DATETIME2 NOT NULL CONSTRAINT DF_bMoneda_FI DEFAULT SYSDATETIME()
);
GO

CREATE TABLE bronze.TipoTransaccion (
    IdTipoTransaccion INT,
    Codigo            VARCHAR(20),
    Nombre            VARCHAR(50),
    RequiereDestino   BIT,
    NaturalezaOrigen  CHAR(1),
    NaturalezaDestino CHAR(1),
    FechaIngesta      DATETIME2 NOT NULL CONSTRAINT DF_bTipoTx_FI DEFAULT SYSDATETIME()
);
GO

CREATE TABLE bronze.SaldoInicialCuenta (
    IdSaldoInicial    BIGINT,
    IdCuenta          BIGINT,
    FechaSaldoInicial DATE,
    SaldoInicial      DECIMAL(18,2),
    IdMoneda          INT,
    FechaIngesta      DATETIME2 NOT NULL CONSTRAINT DF_bSaldoIni_FI DEFAULT SYSDATETIME()
);
GO

/* Transacciones: carga INCREMENTAL (solo se agregan registros nuevos).
   FechaTransaccion se guarda como texto, igual que en el origen. */
CREATE TABLE bronze.Transaccion (
    IdRegistroOrigen  BIGINT,
    IdTransaccion     BIGINT,
    IdCuentaOrigen    BIGINT,
    IdCuentaDestino   BIGINT,
    CodigoSucursal    VARCHAR(10),
    IdTipoTransaccion INT,
    IdMoneda          INT,
    FechaTransaccion  VARCHAR(30),
    FechaRegistro     DATETIME2,
    Monto             DECIMAL(18,2),
    Descripcion       VARCHAR(200),
    NumeroReferencia  VARCHAR(40),
    Estado            CHAR(1),
    FechaIngesta      DATETIME2 NOT NULL CONSTRAINT DF_bTx_FI DEFAULT SYSDATETIME()
);
GO
CREATE INDEX IX_bTransaccion_IdRegistroOrigen ON bronze.Transaccion (IdRegistroOrigen);
GO

/* ---------- Fuente: archivos planos (todo como texto) ---------- */

CREATE TABLE bronze.TipoCambio (
    FechaTipoCambio  VARCHAR(50),
    CodigoMoneda     VARCHAR(50),
    TipoCambioCRC    VARCHAR(50),
    Fuente           VARCHAR(100),
    Referencia       VARCHAR(100),
    FechaIngesta     DATETIME2 NOT NULL CONSTRAINT DF_bTC_FI DEFAULT SYSDATETIME()
);
GO

CREATE TABLE bronze.Sucursal (
    IdSucursal       VARCHAR(50),
    CodigoSucursal   VARCHAR(50),
    Nombre           VARCHAR(150),
    Provincia        VARCHAR(100),
    Canton           VARCHAR(100),
    Estado           VARCHAR(50),
    FechaIngesta     DATETIME2 NOT NULL CONSTRAINT DF_bSuc_FI DEFAULT SYSDATETIME()
);
GO

PRINT 'Tablas Bronze creadas.';
GO
