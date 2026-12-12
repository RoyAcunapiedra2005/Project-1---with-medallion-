/* =====================================================================
   Script 09: Consultas de verificacion (evidencias)
   ---------------------------------------------------------------------
   Ejecutar cada bloque por separado y tomar captura del resultado.
   Son consultas de lectura: no crean tablas ni guardan conteos.
   ===================================================================== */
USE BFN_Medallion;
GO

/* V1. Filas por capa (Bronze -> Silver -> Gold) */
SELECT 'Cliente' AS Entidad,
       (SELECT COUNT(*) FROM bronze.Cliente)            AS Bronze,
       (SELECT COUNT(*) FROM silver.Cliente)            AS Silver,
       (SELECT COUNT(*) FROM gold.DimCliente)           AS Gold
UNION ALL SELECT 'Cuenta',
       (SELECT COUNT(*) FROM bronze.Cuenta), (SELECT COUNT(*) FROM silver.Cuenta), (SELECT COUNT(*) FROM gold.DimCuenta)
UNION ALL SELECT 'Sucursal',
       (SELECT COUNT(*) FROM bronze.Sucursal), (SELECT COUNT(*) FROM silver.Sucursal), (SELECT COUNT(*) FROM gold.DimSucursal)
UNION ALL SELECT 'Moneda',
       (SELECT COUNT(*) FROM bronze.Moneda), (SELECT COUNT(*) FROM silver.Moneda), (SELECT COUNT(*) FROM gold.DimMoneda)
UNION ALL SELECT 'TipoTransaccion',
       (SELECT COUNT(*) FROM bronze.TipoTransaccion), (SELECT COUNT(*) FROM silver.TipoTransaccion), (SELECT COUNT(*) FROM gold.DimTipoTransaccion)
UNION ALL SELECT 'TipoCambio',
       (SELECT COUNT(*) FROM bronze.TipoCambio), (SELECT COUNT(*) FROM silver.TipoCambio), NULL
UNION ALL SELECT 'Transaccion (Gold = movimientos)',
       (SELECT COUNT(*) FROM bronze.Transaccion), (SELECT COUNT(*) FROM silver.Transaccion), (SELECT COUNT(*) FROM gold.FactTransaccion)
UNION ALL SELECT 'Saldo mensual por cuenta',
       NULL, NULL, (SELECT COUNT(*) FROM gold.FactSaldoCuenta);
GO

/* V2. Registros de Bronze que NO pasaron a Silver (no cumplen reglas).
       Se diagnostica con una consulta, sin tabla de errores. */
SELECT b.IdRegistroOrigen, b.IdTransaccion, b.IdCuentaOrigen, b.IdCuentaDestino, b.CodigoSucursal,
       b.IdTipoTransaccion, b.IdMoneda, b.FechaTransaccion, b.Monto, b.Estado
FROM bronze.Transaccion b
WHERE NOT EXISTS (SELECT 1 FROM silver.Transaccion s WHERE s.IdRegistroOrigen = b.IdRegistroOrigen)
ORDER BY b.IdRegistroOrigen;
GO

/* V3. Sin duplicados en los hechos (debe devolver 0 filas) */
SELECT IdRegistroOrigen, TipoMovimiento, COUNT(*) AS Veces
FROM gold.FactTransaccion
GROUP BY IdRegistroOrigen, TipoMovimiento
HAVING COUNT(*) > 1;

SELECT IdCuentaDW, PeriodoAnio, PeriodoMes, COUNT(*) AS Veces
FROM gold.FactSaldoCuenta
GROUP BY IdCuentaDW, PeriodoAnio, PeriodoMes
HAVING COUNT(*) > 1;
GO

/* V4. Transferencias: cada una debe tener 2 movimientos (D y C) */
SELECT EsTransferencia,
       COUNT(DISTINCT IdRegistroOrigen) AS Transacciones,
       COUNT(*)                         AS Movimientos
FROM gold.FactTransaccion
GROUP BY EsTransferencia;
GO

/* V5. Conversion a colones por moneda (MontoCRC = MontoOriginal * TipoCambio) */
SELECT m.CodigoISO,
       COUNT(*)              AS Movimientos,
       SUM(f.MontoOriginal)  AS TotalMonedaOriginal,
       SUM(f.MontoCRC)       AS TotalCRC,
       MIN(f.TipoCambio)     AS TCMinimo,
       MAX(f.TipoCambio)     AS TCMaximo
FROM gold.FactTransaccion f
JOIN gold.DimMoneda m ON m.IdMonedaDW = f.IdMonedaDW
GROUP BY m.CodigoISO;
GO

/* V6. Continuidad de saldos: el saldo inicial de cada mes debe ser igual
       al saldo final del mes anterior (debe devolver 0 filas) */
SELECT s.IdCuentaDW, s.PeriodoAnio, s.PeriodoMes, s.SaldoInicial, p.SaldoFinal AS SaldoFinalMesAnterior
FROM gold.FactSaldoCuenta s
JOIN gold.FactSaldoCuenta p
  ON p.IdCuentaDW = s.IdCuentaDW
 AND DATEFROMPARTS(p.PeriodoAnio, p.PeriodoMes, 1) = DATEADD(MONTH, -1, DATEFROMPARTS(s.PeriodoAnio, s.PeriodoMes, 1))
WHERE s.SaldoInicial <> p.SaldoFinal;
GO

/* V7. Primer periodo = saldo inicial de la cuenta (debe devolver 0 filas) */
SELECT c.NumeroCuenta, s.PeriodoAnio, s.PeriodoMes, s.SaldoInicial, si.SaldoInicial AS SaldoInicialCuenta
FROM gold.FactSaldoCuenta s
JOIN gold.DimCuenta c ON c.IdCuentaDW = s.IdCuentaDW
JOIN silver.SaldoInicialCuenta si ON si.IdCuenta = c.IdCuentaOrigen
WHERE DATEFROMPARTS(s.PeriodoAnio, s.PeriodoMes, 1) = DATEFROMPARTS(YEAR(si.FechaSaldoInicial), MONTH(si.FechaSaldoInicial), 1)
  AND s.SaldoInicial <> si.SaldoInicial;
GO

/* V8. Solo transacciones aprobadas afectan el saldo: la suma de los
       movimientos 'A' debe cuadrar con (SaldoFinal ultimo - SaldoInicial)
       (debe devolver 0 filas) */
;WITH Ultimo AS (
    SELECT IdCuentaDW, SaldoFinal,
           ROW_NUMBER() OVER (PARTITION BY IdCuentaDW ORDER BY PeriodoAnio DESC, PeriodoMes DESC) AS rn
    FROM gold.FactSaldoCuenta
),
Neto AS (
    SELECT IdCuentaDW,
           SUM(CASE WHEN TipoMovimiento = 'C' THEN MontoOriginal ELSE -MontoOriginal END) AS Neto
    FROM gold.FactTransaccion
    WHERE Estado = 'A'
    GROUP BY IdCuentaDW
)
SELECT c.NumeroCuenta, si.SaldoInicial, n.Neto, u.SaldoFinal
FROM gold.DimCuenta c
JOIN silver.SaldoInicialCuenta si ON si.IdCuenta = c.IdCuentaOrigen
JOIN Ultimo u ON u.IdCuentaDW = c.IdCuentaDW AND u.rn = 1
LEFT JOIN Neto n ON n.IdCuentaDW = c.IdCuentaDW
WHERE si.SaldoInicial + ISNULL(n.Neto, 0) <> u.SaldoFinal;
GO

/* V9. Saldos en CRC con tipo de cambio de cierre (cuentas en USD/EUR) */
SELECT TOP (20) c.NumeroCuenta, m.CodigoISO, s.PeriodoAnio, s.PeriodoMes,
       s.SaldoFinal, s.TipoCambioCierre, s.SaldoFinalCRC
FROM gold.FactSaldoCuenta s
JOIN gold.DimCuenta c ON c.IdCuentaDW = s.IdCuentaDW
JOIN gold.DimMoneda m ON m.IdMonedaDW = s.IdMonedaDW
WHERE m.EsBase = 0
ORDER BY c.NumeroCuenta, s.PeriodoAnio, s.PeriodoMes;
GO

/* V10. Consulta analitica de ejemplo: movimientos en CRC por sucursal y mes */
SELECT su.Nombre AS Sucursal, d.Anio, d.Mes, d.NombreMes,
       COUNT(*)        AS Movimientos,
       SUM(f.MontoCRC) AS TotalCRC
FROM gold.FactTransaccion f
JOIN gold.DimSucursal su ON su.IdSucursalDW = f.IdSucursalDW
JOIN gold.DimFecha d     ON d.IdFecha = f.IdFecha
WHERE f.Estado = 'A'
GROUP BY su.Nombre, d.Anio, d.Mes, d.NombreMes
ORDER BY su.Nombre, d.Anio, d.Mes;
GO
