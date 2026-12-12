/* =====================================================================
   BFN - Arquitectura Medallion (Bronze -> Silver -> Gold)
   ISW-623 Bases de Datos Avanzadas - Proyecto 01
   Script 00: Crear base de datos y esquemas
   ---------------------------------------------------------------------
   Capas (una sola base de datos, un esquema por capa):
     bronze -> copia cruda de las fuentes (BFN_Operacional + CSV)
     silver -> datos limpios, tipados, validados y sin duplicados
     gold   -> modelo dimensional (dimensiones + 2 hechos incrementales)
   Requisito: la base BFN_Operacional debe estar restaurada en la misma
   instancia (data/source/BFN_Operacional.bak).
   ===================================================================== */
USE master;
GO

IF DB_ID(N'BFN_Medallion') IS NULL
    CREATE DATABASE BFN_Medallion;
GO

USE BFN_Medallion;
GO

IF SCHEMA_ID(N'bronze') IS NULL EXEC (N'CREATE SCHEMA bronze');
GO
IF SCHEMA_ID(N'silver') IS NULL EXEC (N'CREATE SCHEMA silver');
GO
IF SCHEMA_ID(N'gold')   IS NULL EXEC (N'CREATE SCHEMA gold');
GO

SELECT name AS Esquema
FROM sys.schemas
WHERE name IN (N'bronze', N'silver', N'gold')
ORDER BY name;
GO
