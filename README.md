# BFN – Arquitectura Medallion (Bronze → Silver → Gold)

**Curso:** ISW-623 Bases de Datos Avanzadas – Proyecto 01
**Caso:** Banco Financiero Nacional (BFN)
**Tecnología:** SQL Server, solo T-SQL (procedimientos almacenados y `BULK INSERT`)

Este proyecto reimplementa el proceso de integración de datos del Proyecto 01 con una **arquitectura Medallion** de tres capas. Los datos de `BFN_Operacional` y de los archivos de tipo de cambio y sucursales pasan por **Bronze** (crudo), **Silver** (limpio y validado) y **Gold** (modelo dimensional). Gold tiene **dos hechos con carga incremental**:

1. `gold.FactTransaccion`: movimientos bancarios (transacciones incrementales).
2. `gold.FactSaldoCuenta`: saldos mensuales por cuenta (saldos incrementales).

Por indicación del profesor, la solución **solo carga datos**: no usa tablas de errores, de rechazos ni de conteos o auditoría. Un registro que no cumple las reglas simplemente no avanza a la siguiente capa.

---

## 1. Arquitectura

```mermaid
flowchart LR
    subgraph Fuentes
        OP[(BFN_Operacional<br/>SQL Server)]
        TC[/02_TipoCambio.csv/]
        SU[/03_Sucursales.csv<br/>exportado del .xlsx/]
    end

    subgraph BFN_Medallion
        direction LR
        subgraph B[Bronze - crudo]
            B1[Cliente, Cuenta, Moneda,<br/>TipoTransaccion, SaldoInicialCuenta]
            B2[Transaccion<br/>incremental]
            B3[TipoCambio, Sucursal<br/>texto]
        end
        subgraph S[Silver - limpio y validado]
            S1[Catálogos<br/>MERGE]
            S2[Transaccion<br/>incremental + reglas<br/>+ MontoCRC]
            S3[TipoCambio<br/>tipado]
        end
        subgraph G[Gold - modelo dimensional]
            D[Dimensiones<br/>Fecha, Moneda, Sucursal,<br/>Cliente, Cuenta, TipoTransaccion]
            F1[FactTransaccion<br/>incremental]
            F2[FactSaldoCuenta<br/>incremental]
        end
    end

    OP --> B1 & B2
    TC --> B3
    SU --> B3
    B1 --> S1
    B2 --> S2
    B3 --> S1 & S3
    S1 --> D
    S3 --> S2
    S2 --> F1
    D --> F1
    F1 --> F2
    S3 --> F2
```

Las tres capas viven en **una sola base de datos** (`BFN_Medallion`), con **un esquema por capa**:

| Capa | Esquema | Qué guarda | Qué hace | Qué NO hace |
|---|---|---|---|---|
| **Bronze** | `bronze` | Copia de las fuentes tal como llegan. Las tablas de SQL Server conservan sus tipos; los CSV se guardan todo como texto. Cada fila tiene `FechaIngesta`. | Extrae. Copia completa de catálogos y archivos; **incremental** para transacciones. | No limpia, no valida, no descarta. |
| **Silver** | `silver` | Datos limpios, tipados, sin duplicados y que cumplen las reglas de negocio. | Limpia textos, convierte fechas y números, elimina duplicados, valida reglas y calcula el monto en CRC. | No modela (no tiene llaves subrogadas ni hechos). |
| **Gold** | `gold` | Modelo estrella: 6 dimensiones y 2 hechos. | Asigna llaves subrogadas, genera los movimientos y calcula los saldos mensuales. | No lee de Bronze ni de las fuentes, solo de Silver. |

**Flujo:** `dbo.usp_EjecutarMedallion` ejecuta `bronze.usp_CargarBronze` → `silver.usp_CargarSilver` → `gold.usp_CargarGold` dentro de una transacción. Si un paso falla, no queda nada a medias. Cada capa también se puede ejecutar y probar por separado.

---

## 2. Estructura del repositorio

```text
BFN_Medallion/
├── README.md                     este documento
├── data/source/                  fuentes de datos
│   ├── BFN_Operacional.bak       respaldo de la base operacional
│   ├── 02_TipoCambio.csv
│   ├── 03_Sucursales.xlsx        archivo original
│   └── 03_Sucursales.csv         mismo contenido exportado a CSV (lo usa BULK INSERT)
└── sql/                          ejecutar en orden
    ├── 00_crear_base_datos_y_esquemas.sql
    ├── 01_crear_tablas_bronze.sql
    ├── 02_cargar_bronze.sql
    ├── 03_crear_tablas_silver.sql
    ├── 04_transformar_silver.sql
    ├── 05_crear_modelo_gold.sql
    ├── 06_cargar_gold_dimensiones_y_fact_transaccion.sql
    ├── 07_cargar_gold_fact_saldo_y_orquestador.sql
    ├── 08_prueba_incremental.sql
    └── 09_consultas_verificacion.sql
```

| Script | Capa | Contenido |
|---|---|---|
| 00 | – | Crea la base `BFN_Medallion` y los esquemas `bronze`, `silver`, `gold`. |
| 01 | Bronze | Tablas Bronze. |
| 02 | Bronze | `bronze.usp_CargarCatalogos`, `usp_CargarArchivos`, `usp_CargarTransacciones`, `usp_CargarBronze`. |
| 03 | Silver | Tablas Silver. |
| 04 | Silver | `silver.fn_LimpiarTexto`, `usp_CargarCatalogos`, `usp_CargarTipoCambio`, `usp_CargarTransacciones`, `usp_CargarSilver`. |
| 05 | Gold | Dimensiones y los 2 hechos. |
| 06 | Gold | `gold.usp_CargarDimFecha`, `usp_CargarDimensiones`, `usp_CargarFactTransaccion`. |
| 07 | Gold | `gold.usp_CargarFactSaldoCuenta`, `usp_CargarGold` y el orquestador `dbo.usp_EjecutarMedallion`. |
| 08 | Prueba | Inserta transacciones nuevas en el origen para probar la carga incremental. |
| 09 | Prueba | Consultas de verificación (evidencias). |

---

## 3. Capa Bronze

| Tabla | Fuente | Tipo de carga |
|---|---|---|
| `bronze.Cliente`, `Cuenta`, `Moneda`, `TipoTransaccion`, `SaldoInicialCuenta` | `BFN_Operacional.dbo.*` | Copia completa (`TRUNCATE` + `INSERT`). Son catálogos pequeños y el origen siempre trae la foto completa. |
| `bronze.TipoCambio` | `02_TipoCambio.csv` (separador `;`) | Copia completa con `BULK INSERT`. Todo como texto. |
| `bronze.Sucursal` | `03_Sucursales.csv` (separador `;`) | Copia completa con `BULK INSERT`. Todo como texto. |
| `bronze.Transaccion` | `BFN_Operacional.dbo.Transaccion` | **Incremental**: solo filas con `IdRegistroOrigen > MAX(IdRegistroOrigen)` ya guardado en Bronze (marca de agua). |

> `BULK INSERT` no puede leer archivos `.xlsx`. Por eso se usa el Excel de sucursales exportado a CSV (`03_Sucursales.csv`), con el mismo contenido.

---

## 4. Capa Silver

### 4.1 Limpieza

`silver.fn_LimpiarTexto` quita el BOM UTF-8, los saltos de línea CR/LF que dejan los archivos de Windows, los TAB, los espacios no separables y los espacios dobles. También quita los espacios al inicio y al final. Además:

- Los correos pasan a minúsculas y los códigos (ISO, sucursal, tipo, estado) a mayúsculas.
- `NombreCompleto` = Nombre + Apellido.
- Las fechas y montos del CSV se convierten a `DATE` y `DECIMAL(18,4)`.
- `FechaTransaccion` (texto en el origen) se interpreta con formatos fijos, sin depender del idioma del servidor: `aaaa-mm-dd hh:mi:ss` (estilo 121), `dd/mm/aaaa` (103) y `mm-dd-aaaa` (110).

### 4.2 Catálogos

Se cargan con `MERGE`: se insertan los registros nuevos y se actualizan los que cambiaron. Los cambios se detectan con `EXISTS (SELECT origen EXCEPT SELECT destino)`, que también compara bien los `NULL`. Volver a ejecutar no duplica nada.

### 4.3 Transacciones: incremental + reglas de negocio

Solo se procesan las filas de Bronze cuyo `IdRegistroOrigen` aún no está en Silver. Una transacción pasa a Silver **solo si cumple todas las reglas**:

| Regla | Descripción |
|---|---|
| R1 | Fecha válida y no futura. |
| R2 | `Monto > 0` y `Estado` informado. |
| R3 | Tipo de transacción y moneda existen. |
| R4 | La cuenta origen existe y es de la misma moneda que la transacción. |
| R5 | Transferencias: la cuenta destino existe, es distinta de la origen y es de la misma moneda. |
| R6 | La sucursal existe. |
| R7 | Existe tipo de cambio a la fecha. Se usa el último publicado hasta ese día; para CRC (moneda base) es 1. |
| R8 | Sin duplicados por `IdTransaccion` ni por `NumeroReferencia`. Se conserva el registro más antiguo. |

En Silver se agregan `TipoCambioCRC` y `MontoCRC = ROUND(Monto * TipoCambioCRC, 2)`. Así la transacción conserva su moneda original y su equivalente en colones.

Las filas que no cumplen se quedan en Bronze y se vuelven a evaluar en la siguiente ejecución, por ejemplo si después llega su tipo de cambio. Para ver cuáles son **no se usa una tabla de errores**: basta la consulta V2 del script 09. Con los datos del backup quedan fuera 11 de 5 000:

| IdRegistroOrigen | Motivo |
|---|---|
| 1 | `IdTransaccion` duplicado con el registro 2 (se conserva el más antiguo) |
| 100 | Cuenta origen inexistente |
| 101 | Monto = 0 |
| 102 | Monto negativo |
| 103 | Fecha futura (2027) |
| 106 | Tipo de transacción nulo |
| 107 | Transferencia sin cuenta destino |
| 108 | Transferencia a la misma cuenta |
| 109 | Sucursal inexistente (`XX-999`) |
| 110 | Moneda GBP distinta a la de la cuenta y sin tipo de cambio |
| 111 | Registro vacío (fecha, cuenta y monto nulos) |

Los registros 104 (`31/12/2025`) y 105 (`12-30-2025`) tienen formatos de fecha distintos, pero **sí** se cargan porque la fecha se interpreta correctamente.

---

## 5. Capa Gold – Modelo dimensional

```mermaid
erDiagram
    DimFecha ||--o{ FactTransaccion : IdFecha
    DimCuenta ||--o{ FactTransaccion : "IdCuentaDW (afectada / origen / destino)"
    DimCliente ||--o{ FactTransaccion : IdClienteDW
    DimSucursal ||--o{ FactTransaccion : IdSucursalDW
    DimTipoTransaccion ||--o{ FactTransaccion : IdTipoTransaccionDW
    DimMoneda ||--o{ FactTransaccion : IdMonedaDW
    DimCuenta ||--o{ FactSaldoCuenta : IdCuentaDW
    DimFecha ||--o{ FactSaldoCuenta : "IdFecha (cierre de mes)"
    DimMoneda ||--o{ FactSaldoCuenta : IdMonedaDW
    DimCliente ||--o{ DimCuenta : IdClienteDW
    DimSucursal ||--o{ DimCuenta : IdSucursalDW
    DimMoneda ||--o{ DimCuenta : IdMonedaDW

    FactTransaccion {
        bigint IdMovimientoDW PK
        bigint IdRegistroOrigen "llave de negocio"
        char TipoMovimiento "D o C"
        bit EsTransferencia
        char Estado
        decimal MontoOriginal
        decimal TipoCambio
        decimal MontoCRC
        datetime2 FechaCarga
    }
    FactSaldoCuenta {
        bigint IdSaldoDW PK
        int PeriodoAnio
        int PeriodoMes
        decimal SaldoInicial
        decimal TotalCreditos
        decimal TotalDebitos
        decimal TotalComisiones
        decimal SaldoFinal
        decimal TipoCambioCierre
        decimal SaldoFinalCRC
        datetime2 FechaCarga
    }
```

**Dimensiones** (SCD tipo 1, con `MERGE`, llaves subrogadas `IDENTITY`):

- `DimFecha`: calendario de años completos según el rango de los datos. `IdFecha = aaaammdd`; los nombres de mes y día no dependen del idioma del servidor.
- `DimMoneda`, `DimSucursal`, `DimCliente`, `DimTipoTransaccion`.
- `DimCuenta`, con referencias a cliente, sucursal y moneda.

Las dimensiones se cargan **antes** que los hechos.

### 5.1 Hecho 1 – `gold.FactTransaccion` (incremental)

- **Grano:** un movimiento sobre una cuenta.
- Toda transacción genera un movimiento en la cuenta origen. Una **transferencia genera dos**: débito (`D`) en la cuenta que envía y crédito (`C`) en la que recibe. El tipo de movimiento sale de `NaturalezaOrigen` / `NaturalezaDestino` del tipo de transacción.
- Guarda `MontoOriginal` (moneda original), `TipoCambio` y `MontoCRC`.
- **Incremental:** solo se insertan movimientos que no existen todavía. La llave única es (`IdRegistroOrigen`, `TipoMovimiento`). Volver a ejecutar no duplica nada.
- Incluye transacciones de cualquier estado; solo las aprobadas (`A`) afectan los saldos.
- `FechaCarga` registra cuándo entró cada movimiento. El hecho de saldos la usa para saber qué es nuevo.

### 5.2 Hecho 2 – `gold.FactSaldoCuenta` (incremental)

- **Grano:** una cuenta por mes, con una fila aunque ese mes no tenga movimientos.
- Reglas del enunciado:
  - Solo afectan los saldos las transacciones aprobadas (`Estado = 'A'`).
  - Las transferencias ya llegan como 2 movimientos desde el hecho 1.
  - El saldo inicial del primer período es el saldo inicial de la cuenta (`SaldoInicialCuenta`).
  - El saldo inicial de cada mes siguiente es el saldo final del mes anterior.
  - `SaldoFinal = SaldoInicial + TotalCreditos − TotalDebitos`. Las comisiones forman parte de los débitos; `TotalComisiones` es informativo.
  - `SaldoFinalCRC = SaldoFinal × TipoCambioCierre`, donde el tipo de cierre es el último publicado hasta el último día del mes.

**Estrategia incremental.** No se borra ni se recalcula todo. Para cada cuenta se determina **desde qué mes** hay que recalcular:

| Caso | Mes desde el que se recalcula |
|---|---|
| a) La cuenta aún no tiene saldos | El mes de su saldo inicial |
| b) Llegaron movimientos nuevos (`FactTransaccion.FechaCarga` > última carga de sus saldos) | El mes más antiguo de esos movimientos. Así se cubren las **transacciones atrasadas**. |
| c) Aparece un mes nuevo en los datos | El mes siguiente al último período calculado |

Se toma el menor entre b) y c). El cálculo arranca del `SaldoFinal` del mes anterior ya guardado, acumula mes a mes con `SUM() OVER (ORDER BY mes)` y aplica el resultado con `MERGE`: actualiza los períodos existentes e inserta los nuevos. **Las cuentas sin cambios no se tocan.**

---

## 6. Ejecución

### Requisitos

- SQL Server 2017 o superior (se usa `CREATE OR ALTER`, `DROP ... IF EXISTS` y `CODEPAGE = '65001'`). El backup `BFN_Operacional.bak` se generó con SQL Server 2025 (versión 17), así que debe restaurarse en una instancia de esa versión o superior.
- SSMS o Azure Data Studio.

### Paso 1 – Restaurar la base operacional

Restaurar `data/source/BFN_Operacional.bak` con el nombre `BFN_Operacional` en la misma instancia.

### Paso 2 – Copiar los archivos

`BULK INSERT` lee los archivos **desde el servicio de SQL Server**, no desde tu usuario.

1. Crear la carpeta `C:\SQLData\BFN\`.
2. Copiar ahí `02_TipoCambio.csv` y `03_Sucursales.csv`.
3. Si aparece *"Cannot bulk load because the file could not be opened"*, dar permiso de lectura a la cuenta del servicio (por ejemplo `NT Service\MSSQLSERVER`).

### Paso 3 – Crear los objetos

Ejecutar en orden los scripts `00` a `07` de la carpeta `sql/`.

### Paso 4 – Cargar

```sql
USE BFN_Medallion;
EXEC dbo.usp_EjecutarMedallion @RutaArchivos = N'C:\SQLData\BFN\';
```

Cada capa también se puede ejecutar por separado:

```sql
EXEC bronze.usp_CargarBronze @RutaArchivos = N'C:\SQLData\BFN\';
EXEC silver.usp_CargarSilver;
EXEC gold.usp_CargarGold;
```

### Paso 5 – Verificar

Ejecutar los bloques de `sql/09_consultas_verificacion.sql` y guardar las capturas.

---

## 7. Pruebas realizadas y resultados

Las pruebas se ejecutaron con el backup original.

### Prueba 1 – Carga inicial

| Entidad | Bronze | Silver | Gold |
|---|---:|---:|---:|
| Cliente | 200 | 200 | 200 |
| Cuenta | 300 | 300 | 300 |
| Sucursal | 10 | 10 | 10 |
| Moneda | 4 | 4 | 4 |
| TipoTransaccion | 5 | 5 | 5 |
| TipoCambio | 730 | 730 | – |
| Transaccion | 5 000 | 4 989 | **5 984 movimientos** (3 994 simples + 995 transferencias × 2) |
| Saldos | – | – | **3 900** (300 cuentas × 13 meses, ene-2025 a ene-2026) |

### Prueba 2 – Reproceso sin cambios

Volver a ejecutar `dbo.usp_EjecutarMedallion` sin cambios en el origen deja **todos los conteos iguales**, y **ningún saldo se recalcula** (su `FechaCarga` no cambia). No hay duplicados (V3).

### Prueba 3 – Carga incremental (`sql/08_prueba_incremental.sql`)

Se insertan 6 transacciones nuevas en el origen: 3 simples y 2 transferencias en enero 2026, más **1 depósito atrasado con fecha junio 2025**.

| | Antes | Después |
|---|---:|---:|
| `bronze.Transaccion` | 5 000 | 5 006 (+6) |
| `silver.Transaccion` | 4 989 | 4 995 (+6) |
| `gold.FactTransaccion` | 5 984 | 5 992 (+8: 4 simples + 2 transferencias × 2) |
| `gold.FactSaldoCuenta` | 3 900 | 3 900 (se **actualizan** 15 períodos) |

Los 15 períodos actualizados corresponden a enero 2026 de las 7 cuentas afectadas, más 8 períodos (junio 2025 a enero 2026) de la cuenta con el depósito atrasado. Los otros 3 885 períodos no se tocaron.

### Prueba 4 – Incremental = recálculo completo

Se vació `gold.FactSaldoCuenta` y se recalculó todo desde cero. Los **3 900 períodos coinciden exactamente** con el resultado incremental.

### Validaciones (script 09)

| Consulta | Resultado |
|---|---|
| V3 – duplicados en hechos | 0 filas |
| V4 – transferencias | 997 transferencias → 1 994 movimientos |
| V6 – saldo inicial = saldo final del mes anterior | 0 diferencias |
| V7 – primer período = saldo inicial de la cuenta | 0 diferencias |
| V8 – saldo inicial + movimientos aprobados = saldo final | 0 diferencias |

---

## 8. Decisiones de diseño

| Decisión | Motivo |
|---|---|
| Una base con 3 esquemas | Es más simple de desplegar y explicar; el esquema identifica la capa. |
| Sin tablas de errores, rechazos ni auditoría | Requisito del profesor: solo cargar datos. Los rechazados se pueden consultar comparando Bronze contra Silver (V2). |
| Marca de agua por `IdRegistroOrigen` en Bronze | Es `IDENTITY` en el origen, así que siempre crece. |
| `NOT EXISTS` en Silver y Gold | Hace la carga idempotente: volver a ejecutar no duplica nada. |
| Conversión a CRC en Silver | El tipo de cambio es parte de la limpieza y conformación del dato; Gold solo modela. |
| Saldos con `FechaCarga` en lugar de una tabla de control | Permite saber qué es nuevo sin crear tablas adicionales. |
| Rechazar transacciones con moneda distinta a la de la cuenta | El saldo de la cuenta se lleva en su propia moneda; mezclar monedas lo haría incorrecto. |

**Limitación conocida:** la marca de agua detecta transacciones **nuevas**. Si en el origen se modificara una transacción ya cargada (por ejemplo, de `P` a `A`), no se volvería a extraer. En el modelo del banco, los cambios de estado generan un nuevo registro.

---

## 9. Equipo y distribución del trabajo

El proyecto se subió a Git en tres partes, una por integrante:

| Parte | Integrante | Contenido |
|---|---|---|
| 1 – Estructura, fuentes y Bronze | Jereny Mendoza Ramirez | `data/source/`, `.gitignore`, scripts `00`, `01`, `02` |
| 2 – Silver y modelo Gold | Deyner Ramirez Boza| scripts `03`, `04`, `05` |
| 3 – Hechos incrementales, pruebas y documentación | Roy Acuña Piedra | scripts `06`, `07`, `08`, `09`, `README.md` |
