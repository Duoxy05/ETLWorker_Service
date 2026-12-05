-- =====================================================================
-- 09_verificacion_hechos.sql
-- Consultas para comprobar (y capturar como evidencia) la tabla de hechos cargada.
-- Ejecuta cada consulta por separado: selecciónala y presiona Ctrl+Shift+Enter (Execute Selected).
-- Valores esperados con los datos del proyecto = las mismas cifras de control de la tarea de Modelado.
-- =====================================================================
USE SistemaOpinionesDW;

-- 1) Total de opiniones y su origen.  Esperado: 900 = 500 Encuesta + 200 Web + 200 Red social
--    (Facebook 68, Instagram 77, Twitter 55).
SELECT f.Canal, f.Plataforma, COUNT(*) AS opiniones
FROM Fact_Opiniones o
JOIN Dim_Fuente f ON f.IdFuente = o.IdFuente
GROUP BY f.Canal, f.Plataforma
ORDER BY f.Canal, f.Plataforma;

SELECT COUNT(*) AS total_opiniones FROM Fact_Opiniones;

-- 2) Sentimiento oficial vs. sentimiento por texto.
--    Esperado: oficial 339 / 263 / 298  y  por texto 350 / 275 / 275  (Positiva / Neutra / Negativa)
SELECT s.IdSentimiento, s.Nombre,
       (SELECT COUNT(*) FROM Fact_Opiniones WHERE IdSentimiento      = s.IdSentimiento) AS oficial,
       (SELECT COUNT(*) FROM Fact_Opiniones WHERE IdSentimientoTexto = s.IdSentimiento) AS por_texto
FROM Dim_Sentimiento s
ORDER BY s.IdSentimiento;

-- 3) Puntaje y satisfacción.  Esperado: promedio 3.04 | 700 con puntaje | 900 total | 37.7 % satisfechos
SELECT ROUND(AVG(Puntaje), 2)                                  AS promedio_puntaje,
       COUNT(Puntaje)                                          AS opiniones_con_puntaje,
       COUNT(*)                                                AS total_opiniones,
       ROUND(100.0 * SUM(IdSentimiento = 1) / COUNT(*), 1)     AS pct_satisfechos
FROM Fact_Opiniones;

-- 4) Texto que contradice al puntaje.  Esperado: 58, todas de Web
SELECT f.Canal, COUNT(*) AS texto_no_coincide
FROM Fact_Opiniones o
JOIN Dim_Fuente f ON f.IdFuente = o.IdFuente
WHERE o.TextoNoCoincide = TRUE
GROUP BY f.Canal;

-- 5) Miembros especiales: las opiniones con ID vacío o inexistente NO se pierden.
--    Esperado: anónimos 88 | clientes no encontrados 473 | productos no encontrados 407 | fechas desconocidas 0
--    y 582 opiniones con alguna referencia huérfana (el mismo 582 de la actividad de extracción).
SELECT SUM(IdCliente = -1)                               AS clientes_anonimos,
       SUM(IdCliente = -2)                               AS clientes_no_encontrados,
       SUM(IdProducto = -1)                              AS productos_no_encontrados,
       SUM(IdFecha = -1)                                 AS fechas_desconocidas,
       SUM(IdCliente < 0 OR IdProducto < 0 OR IdFecha < 0) AS opiniones_con_referencia_huerfana
FROM Fact_Opiniones;

-- 6) Integridad. Las dos consultas deben devolver 0 filas.
SELECT o.IdOpinion
FROM Fact_Opiniones o
LEFT JOIN Dim_Cliente      c  ON c.IdCliente      = o.IdCliente
LEFT JOIN Dim_Fuente       f  ON f.IdFuente       = o.IdFuente
LEFT JOIN Dim_Producto     p  ON p.IdProducto     = o.IdProducto
LEFT JOIN Dim_Fecha        df ON df.IdFecha       = o.IdFecha
LEFT JOIN Dim_Sentimiento  s1 ON s1.IdSentimiento = o.IdSentimiento
LEFT JOIN Dim_Sentimiento  s2 ON s2.IdSentimiento = o.IdSentimientoTexto
WHERE c.IdCliente IS NULL OR f.IdFuente IS NULL OR p.IdProducto IS NULL
   OR df.IdFecha IS NULL OR s1.IdSentimiento IS NULL OR s2.IdSentimiento IS NULL;

SELECT IdFuente, IdOrigen, COUNT(*) AS veces
FROM Fact_Opiniones
GROUP BY IdFuente, IdOrigen
HAVING COUNT(*) > 1;

-- 7) Muestra de filas: una normal, una anónima (-1) y una con cliente no encontrado (-2).
SELECT o.IdOpinion, f.Canal, f.Plataforma, o.IdOrigen, o.IdCliente, o.IdClienteOrigen, o.IdProducto,
       o.IdFecha, o.Puntaje, o.IdSentimiento, o.IdSentimientoTexto, o.TextoNoCoincide, LEFT(o.Comentario, 45) AS comentario
FROM Fact_Opiniones o
JOIN Dim_Fuente f ON f.IdFuente = o.IdFuente
WHERE o.IdOrigen IN ('1', 'W0001', 'T0001')       -- la primera opinión de cada fuente
   OR o.IdOpinion IN (SELECT MIN(IdOpinion) FROM Fact_Opiniones WHERE IdCliente = -1)
   OR o.IdOpinion IN (SELECT MIN(IdOpinion) FROM Fact_Opiniones WHERE IdCliente = -2)
ORDER BY o.IdOpinion;

-- 8) Consulta analítica con la estrella (demuestra que hechos y dimensiones encajan).
--    Esperado: Producto_3 con 31 opiniones y 15 negativas (48.4 %) encabeza el ranking.
SELECT p.Nombre, COUNT(*) AS opiniones, SUM(o.IdSentimiento = 3) AS negativas,
       ROUND(100.0 * SUM(o.IdSentimiento = 3) / COUNT(*), 1) AS pct_negativas
FROM Fact_Opiniones o
JOIN Dim_Producto p ON p.IdProducto = o.IdProducto
WHERE p.EsEspecial = FALSE
GROUP BY p.IdProducto, p.Nombre
HAVING COUNT(*) >= 5
ORDER BY negativas DESC, pct_negativas DESC
LIMIT 5;

-- 9) Bitácora de la carga de hechos (una fila por ejecución).
SELECT * FROM etl_carga_hechos ORDER BY Id;
