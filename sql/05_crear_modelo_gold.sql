/* =====================================================================
   Script 05: Modelo dimensional de la capa GOLD (esquema estrella)
   ---------------------------------------------------------------------
   Dimensiones: DimFecha, DimMoneda, DimSucursal, DimCliente, DimCuenta,
                DimTipoTransaccion
   Hechos:
     gold.FactTransaccion  -> un MOVIMIENTO por fila (incremental).
                              Una transferencia genera 2 filas:
                              debito en la cuenta origen y credito en
                              la cuenta destino.
     gold.FactSaldoCuenta  -> saldo de cada cuenta por mes (incremental).
   Gold solo lee de Silver (nunca de Bronze ni de BFN_Operacional).
   ===================================================================== */
USE BFN_Medallion;
GO

DROP TABLE IF EXISTS gold.FactSaldoCuenta;
DROP TABLE IF EXISTS gold.FactTransaccion;
DROP TABLE IF EXISTS gold.DimCuenta;
DROP TABLE IF EXISTS gold.DimCliente;
DROP TABLE IF EXISTS gold.DimSucursal;
DROP TABLE IF EXISTS gold.DimMoneda;
DROP TABLE IF EXISTS gold.DimTipoTransaccion;
DROP TABLE IF EXISTS gold.DimFecha;
GO

/* =========================== DIMENSIONES =========================== */

CREATE TABLE gold.DimFecha (
    IdFecha      INT          NOT NULL CONSTRAINT PK_DimFecha PRIMARY KEY,   -- aaaammdd
    Fecha        DATE         NOT NULL CONSTRAINT UQ_DimFecha_Fecha UNIQUE,
    Anio         INT          NOT NULL,
    Trimestre    INT          NOT NULL,
    Mes          INT          NOT NULL,
    NombreMes    VARCHAR(20)  NOT NULL,
    Dia          INT          NOT NULL,
    NombreDia    VARCHAR(20)  NOT NULL,
    EsFinDeMes   BIT          NOT NULL
);
GO

CREATE TABLE gold.DimMoneda (
    IdMonedaDW      INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_DimMoneda PRIMARY KEY,
    IdMonedaOrigen  INT          NOT NULL CONSTRAINT UQ_DimMoneda_Origen UNIQUE,
    CodigoISO       CHAR(3)      NOT NULL,
    Nombre          VARCHAR(40)  NOT NULL,
    EsBase          BIT          NOT NULL
);
GO

CREATE TABLE gold.DimSucursal (
    IdSucursalDW     INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_DimSucursal PRIMARY KEY,
    IdSucursalOrigen INT          NOT NULL CONSTRAINT UQ_DimSucursal_Origen UNIQUE,
    CodigoSucursal   VARCHAR(10)  NOT NULL,
    Nombre           VARCHAR(80)  NULL,
    Provincia        VARCHAR(40)  NULL,
    Canton           VARCHAR(40)  NULL,
    Estado           CHAR(1)      NULL
);
GO

CREATE TABLE gold.DimCliente (
    IdClienteDW      INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_DimCliente PRIMARY KEY,
    IdClienteOrigen  INT          NOT NULL CONSTRAINT UQ_DimCliente_Origen UNIQUE,
    Identificacion   VARCHAR(20)  NULL,
    NombreCompleto   VARCHAR(121) NULL,
    Correo           VARCHAR(120) NULL,
    Telefono         VARCHAR(20)  NULL,
    FechaNacimiento  DATE         NULL,
    Estado           CHAR(1)      NULL
);
GO

CREATE TABLE gold.DimTipoTransaccion (
    IdTipoTransaccionDW     INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_DimTipoTx PRIMARY KEY,
    IdTipoTransaccionOrigen INT         NOT NULL CONSTRAINT UQ_DimTipoTx_Origen UNIQUE,
    Codigo                  VARCHAR(20) NOT NULL,
    Nombre                  VARCHAR(50) NOT NULL,
    RequiereDestino         BIT         NOT NULL,
    NaturalezaOrigen        CHAR(1)     NOT NULL,
    NaturalezaDestino       CHAR(1)     NULL
);
GO

CREATE TABLE gold.DimCuenta (
    IdCuentaDW       INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_DimCuenta PRIMARY KEY,
    IdCuentaOrigen   BIGINT       NOT NULL CONSTRAINT UQ_DimCuenta_Origen UNIQUE,
    NumeroCuenta     VARCHAR(24)  NOT NULL,
    IdClienteDW      INT          NULL CONSTRAINT FK_DimCuenta_Cliente  REFERENCES gold.DimCliente (IdClienteDW),
    IdSucursalDW     INT          NULL CONSTRAINT FK_DimCuenta_Sucursal REFERENCES gold.DimSucursal (IdSucursalDW),
    IdMonedaDW       INT          NOT NULL CONSTRAINT FK_DimCuenta_Moneda REFERENCES gold.DimMoneda (IdMonedaDW),
    TipoCuenta       VARCHAR(20)  NULL,
    FechaApertura    DATE         NULL,
    Estado           CHAR(1)      NULL
);
GO

/* ============================= HECHOS ============================== */

CREATE TABLE gold.FactTransaccion (
    IdMovimientoDW       BIGINT IDENTITY(1,1) NOT NULL CONSTRAINT PK_FactTransaccion PRIMARY KEY,
    IdFecha              INT    NOT NULL CONSTRAINT FK_FT_Fecha     REFERENCES gold.DimFecha (IdFecha),
    IdCuentaDW           INT    NOT NULL CONSTRAINT FK_FT_Cuenta    REFERENCES gold.DimCuenta (IdCuentaDW),   -- cuenta afectada
    IdCuentaOrigenDW     INT    NOT NULL CONSTRAINT FK_FT_CuentaOri REFERENCES gold.DimCuenta (IdCuentaDW),
    IdCuentaDestinoDW    INT    NULL     CONSTRAINT FK_FT_CuentaDes REFERENCES gold.DimCuenta (IdCuentaDW),
    IdClienteDW          INT    NULL     CONSTRAINT FK_FT_Cliente   REFERENCES gold.DimCliente (IdClienteDW),
    IdSucursalDW         INT    NOT NULL CONSTRAINT FK_FT_Sucursal  REFERENCES gold.DimSucursal (IdSucursalDW),
    IdTipoTransaccionDW  INT    NOT NULL CONSTRAINT FK_FT_TipoTx    REFERENCES gold.DimTipoTransaccion (IdTipoTransaccionDW),
    IdMonedaDW           INT    NOT NULL CONSTRAINT FK_FT_Moneda    REFERENCES gold.DimMoneda (IdMonedaDW),
    IdRegistroOrigen     BIGINT NOT NULL,          -- llave de negocio (trazabilidad hasta el origen)
    IdTransaccion        BIGINT NOT NULL,
    NumeroReferencia     VARCHAR(40)   NULL,
    TipoMovimiento       CHAR(1)       NOT NULL,   -- D = debito, C = credito
    EsTransferencia      BIT           NOT NULL,
    Estado               CHAR(1)       NOT NULL,   -- A = aprobada (solo estas afectan saldos)
    FechaTransaccion     DATETIME2(0)  NOT NULL,
    MontoOriginal        DECIMAL(18,2) NOT NULL,   -- en la moneda original
    TipoCambio           DECIMAL(18,4) NOT NULL,
    MontoCRC             DECIMAL(18,2) NOT NULL,   -- equivalente en colones
    FechaCarga           DATETIME2(7)  NOT NULL CONSTRAINT DF_FT_FechaCarga DEFAULT SYSDATETIME(),
    CONSTRAINT UQ_FactTransaccion_Movimiento UNIQUE (IdRegistroOrigen, TipoMovimiento)
);
GO
CREATE INDEX IX_FactTransaccion_Cuenta ON gold.FactTransaccion (IdCuentaDW, FechaTransaccion)
    INCLUDE (Estado, TipoMovimiento, MontoOriginal, IdTipoTransaccionDW, FechaCarga);
GO

CREATE TABLE gold.FactSaldoCuenta (
    IdSaldoDW         BIGINT IDENTITY(1,1) NOT NULL CONSTRAINT PK_FactSaldoCuenta PRIMARY KEY,
    IdCuentaDW        INT    NOT NULL CONSTRAINT FK_FS_Cuenta REFERENCES gold.DimCuenta (IdCuentaDW),
    IdFecha           INT    NOT NULL CONSTRAINT FK_FS_Fecha  REFERENCES gold.DimFecha (IdFecha),   -- cierre del mes
    IdMonedaDW        INT    NOT NULL CONSTRAINT FK_FS_Moneda REFERENCES gold.DimMoneda (IdMonedaDW),
    PeriodoAnio       INT    NOT NULL,
    PeriodoMes        INT    NOT NULL,
    SaldoInicial      DECIMAL(18,2) NOT NULL,   -- moneda de la cuenta
    TotalCreditos     DECIMAL(18,2) NOT NULL,   -- depositos + transferencias recibidas
    TotalDebitos      DECIMAL(18,2) NOT NULL,   -- retiros, pagos, transferencias enviadas, comisiones
    TotalComisiones   DECIMAL(18,2) NOT NULL,   -- informativo (ya incluido en TotalDebitos)
    SaldoFinal        DECIMAL(18,2) NOT NULL,
    TipoCambioCierre  DECIMAL(18,4) NULL,       -- tipo de cambio del cierre del periodo
    SaldoFinalCRC     DECIMAL(18,2) NULL,
    FechaCarga        DATETIME2(7)  NOT NULL CONSTRAINT DF_FS_FechaCarga DEFAULT SYSDATETIME(),
    CONSTRAINT UQ_FactSaldoCuenta_Periodo UNIQUE (IdCuentaDW, PeriodoAnio, PeriodoMes)
);
GO

PRINT 'Modelo Gold creado.';
GO
