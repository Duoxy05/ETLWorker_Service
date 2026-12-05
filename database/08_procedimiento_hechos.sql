-- =====================================================================
-- 08_procedimiento_hechos.sql   (MySQL 8.0.4 o superior)
-- Procedimiento almacenado que carga la tabla de hechos Fact_Opiniones.
--
-- Mismo patrón que los procedimientos de las dimensiones (04_procedimientos_dimensiones.sql):
--   * recibe TODAS las filas como un arreglo JSON en un parámetro (p_filas) y las expande con JSON_TABLE;
--   * devuelve por parámetros de salida: p_insertadas, p_existentes, p_codigo y p_result (mensaje);
--   * corre en UNA transacción con manejador de errores (ROLLBACK + código -1).
--
-- "SOLO SE CARGA LO NECESARIO" (nota de la actividad). Antes de insertar, el procedimiento garantiza:
--   1) PRECONDICIÓN: las dimensiones están completas (sentimientos 1-3, miembros especiales -1/-2 de cliente,
--      -1 de producto, -1 de fecha, y cada Canal/Plataforma recibido existe en Dim_Fuente). Si no: código 3 y NO inserta.
--   2) NO DUPLICA: cuenta con COUNT(*) las opiniones que ya existen (clave IdFuente + IdOrigen) y solo inserta las
--      que faltan. Repetir la carga no inserta nada: código 1, "SE ENCUENTRAN REGISTRADAS".
--
-- Las claves de las dimensiones las resuelve el procedimiento (el Worker no conoce las dimensiones):
--   IdCliente  : vacío en el origen -> -1 (Anónimo); no existe en Dim_Cliente -> -2 (Cliente no encontrado)
--   IdProducto : vacío o inexistente -> -1 (Producto no encontrado)
--   IdFecha    : fecha vacía, inválida o fuera del calendario -> -1 (Fecha desconocida)
--   IdFuente   : se busca en Dim_Fuente por Canal + Plataforma
--
-- Códigos de retorno (p_codigo):  0 = se insertó al menos una fila
--                                 1 = SE ENCUENTRA(N) REGISTRADA(S): no se insertó nada
--                                 2 = no se recibieron filas
--                                 3 = DIMENSIONES INCOMPLETAS: no se insertó nada
--                                -1 = error (se hizo ROLLBACK; el motivo va en p_result)
--
-- Ejecutar como administrador (root) DESPUÉS de 07_dw_hechos.sql.
-- =====================================================================
USE SistemaOpinionesDW;

DELIMITER $$

DROP PROCEDURE IF EXISTS usp_LoadFactOpiniones$$
CREATE PROCEDURE usp_LoadFactOpiniones(
    IN  p_filas      LONGTEXT CHARACTER SET utf8mb4,
    OUT p_insertadas INT,
    OUT p_existentes INT,
    OUT p_codigo     INT,
    OUT p_result     VARCHAR(500))
    SQL SECURITY DEFINER
BEGIN
    DECLARE v_total       INT DEFAULT 0;
    DECLARE v_faltan      INT DEFAULT 0;
    DECLARE v_sin_fuente  INT DEFAULT 0;
    DECLARE v_msg         TEXT;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 v_msg = MESSAGE_TEXT;
        ROLLBACK;
        SET p_insertadas = 0;
        SET p_existentes = 0;
        SET p_codigo     = -1;
        SET p_result     = CONCAT('Fact_Opiniones: ERROR - ', LEFT(v_msg, 400));
    END;

    SET p_insertadas = 0;
    SET p_existentes = 0;
    SET p_codigo     = 0;
    SET p_result     = '';

    IF p_filas IS NULL OR NOT JSON_VALID(p_filas) THEN
        SET p_codigo = 2;
        SET p_result = 'Fact_Opiniones: no se recibieron filas para procesar (JSON vacío o inválido).';
    ELSEIF JSON_TYPE(p_filas) <> 'ARRAY' THEN
        SET p_codigo = 2;
        SET p_result = 'Fact_Opiniones: el parámetro debe ser un arreglo JSON de filas.';
    ELSE
        -- Filas recibidas
        SELECT COUNT(*) INTO v_total
        FROM JSON_TABLE(p_filas, '$[*]' COLUMNS (
            IdOrigen   VARCHAR(20) CHARACTER SET utf8mb4 PATH '$.IdOrigen',
            Canal      VARCHAR(20) CHARACTER SET utf8mb4 PATH '$.Canal',
            Plataforma VARCHAR(30) CHARACTER SET utf8mb4 PATH '$.Plataforma'
        )) AS j;

        IF v_total = 0 THEN
            SET p_codigo = 2;
            SET p_result = 'Fact_Opiniones: no se recibieron filas para procesar.';
        ELSE
            -- PRECONDICIÓN 1: sentimientos 1-3 y miembros especiales de cliente, producto y fecha.
            SELECT (3 - (SELECT COUNT(*) FROM Dim_Sentimiento WHERE IdSentimiento IN (1, 2, 3)))
                 + (2 - (SELECT COUNT(*) FROM Dim_Cliente     WHERE IdCliente     IN (-1, -2)))
                 + (1 - (SELECT COUNT(*) FROM Dim_Producto    WHERE IdProducto    = -1))
                 + (1 - (SELECT COUNT(*) FROM Dim_Fecha       WHERE IdFecha       = -1))
              INTO v_faltan;

            -- PRECONDICIÓN 2: todo Canal/Plataforma recibido debe existir en Dim_Fuente.
            SELECT COUNT(*) INTO v_sin_fuente
            FROM JSON_TABLE(p_filas, '$[*]' COLUMNS (
            IdOrigen   VARCHAR(20) CHARACTER SET utf8mb4 PATH '$.IdOrigen',
            Canal      VARCHAR(20) CHARACTER SET utf8mb4 PATH '$.Canal',
            Plataforma VARCHAR(30) CHARACTER SET utf8mb4 PATH '$.Plataforma'
            )) AS j
            WHERE NOT EXISTS (SELECT 1 FROM Dim_Fuente d
                              WHERE d.Canal      = (j.Canal      COLLATE utf8mb4_0900_ai_ci)
                                AND d.Plataforma = (j.Plataforma COLLATE utf8mb4_0900_ai_ci));

            IF v_faltan > 0 OR v_sin_fuente > 0 THEN
                SET p_codigo = 3;
                SET p_result = CONCAT('Fact_Opiniones: DIMENSIONES INCOMPLETAS (', v_faltan,
                                      ' miembro(s) especial(es) o sentimiento(s) faltante(s); ', v_sin_fuente,
                                      ' fila(s) con una fuente que no existe en Dim_Fuente). Cargue primero las dimensiones. No se insertó nada.');
            ELSE
                -- Solo lo necesario: ¿cuántas opiniones ya están registradas en el hecho?
                SELECT COUNT(*) INTO p_existentes
                FROM JSON_TABLE(p_filas, '$[*]' COLUMNS (
            IdOrigen   VARCHAR(20) CHARACTER SET utf8mb4 PATH '$.IdOrigen',
            Canal      VARCHAR(20) CHARACTER SET utf8mb4 PATH '$.Canal',
            Plataforma VARCHAR(30) CHARACTER SET utf8mb4 PATH '$.Plataforma'
                )) AS j
                JOIN Dim_Fuente f ON f.Canal      = (j.Canal      COLLATE utf8mb4_0900_ai_ci)
                                 AND f.Plataforma = (j.Plataforma COLLATE utf8mb4_0900_ai_ci)
                WHERE EXISTS (SELECT 1 FROM Fact_Opiniones x
                              WHERE x.IdFuente = f.IdFuente
                                AND x.IdOrigen = (j.IdOrigen COLLATE utf8mb4_0900_ai_ci));

                -- Se insertan solo las que NO existen; las existentes no se tocan.
                START TRANSACTION;

                INSERT INTO Fact_Opiniones
                    (IdCliente, IdFuente, IdProducto, IdFecha, IdSentimiento, IdSentimientoTexto,
                     Puntaje, TextoNoCoincide, IdOrigen, IdClienteOrigen, IdProductoOrigen, Comentario)
                SELECT
                    CASE WHEN j.IdCliente IS NULL THEN -1
                         WHEN c.IdCliente IS NULL THEN -2
                         ELSE c.IdCliente END,
                    f.IdFuente,
                    COALESCE(p.IdProducto, -1),
                    COALESCE(df.IdFecha, -1),
                    j.IdSentimiento,
                    j.IdSentimientoTexto,
                    j.Puntaje,
                    j.TextoNoCoincide,
                    j.IdOrigen,
                    j.IdClienteOrigen,
                    j.IdProductoOrigen,
                    j.Comentario
                FROM JSON_TABLE(p_filas, '$[*]' COLUMNS (
            ord                FOR ORDINALITY,
            IdOrigen           VARCHAR(20)   CHARACTER SET utf8mb4 PATH '$.IdOrigen',
            Canal              VARCHAR(20)   CHARACTER SET utf8mb4 PATH '$.Canal',
            Plataforma         VARCHAR(30)   CHARACTER SET utf8mb4 PATH '$.Plataforma',
            IdClienteOrigen    VARCHAR(20)   CHARACTER SET utf8mb4 PATH '$.IdClienteOrigen',
            IdCliente          INT           PATH '$.IdCliente',
            IdProductoOrigen   VARCHAR(20)   CHARACTER SET utf8mb4 PATH '$.IdProductoOrigen',
            IdProducto         INT           PATH '$.IdProducto',
            Fecha              DATE          PATH '$.Fecha',
            Puntaje            DECIMAL(3,2)  PATH '$.Puntaje',
            IdSentimiento      TINYINT       PATH '$.IdSentimiento',
            IdSentimientoTexto TINYINT       PATH '$.IdSentimientoTexto',
            TextoNoCoincide    TINYINT       PATH '$.TextoNoCoincide',
            Comentario         VARCHAR(2000) CHARACTER SET utf8mb4 PATH '$.Comentario'
                )) AS j
                JOIN Dim_Fuente f      ON f.Canal      = (j.Canal      COLLATE utf8mb4_0900_ai_ci)
                                      AND f.Plataforma = (j.Plataforma COLLATE utf8mb4_0900_ai_ci)
                LEFT JOIN Dim_Cliente  c  ON c.IdCliente  = j.IdCliente
                LEFT JOIN Dim_Producto p  ON p.IdProducto = j.IdProducto
                LEFT JOIN Dim_Fecha    df ON df.Fecha     = j.Fecha
                WHERE NOT EXISTS (SELECT 1 FROM Fact_Opiniones x
                                  WHERE x.IdFuente = f.IdFuente
                                    AND x.IdOrigen = (j.IdOrigen COLLATE utf8mb4_0900_ai_ci))
                ORDER BY j.ord;

                SET p_insertadas = ROW_COUNT();
                COMMIT;

                IF p_insertadas = 0 THEN
                    SET p_codigo = 1;
                    IF v_total = 1 THEN
                        SET p_result = 'Fact_Opiniones: LA FILA SE ENCUENTRA REGISTRADA. No se insertó nada.';
                    ELSE
                        SET p_result = CONCAT('Fact_Opiniones: LAS ', v_total, ' FILAS SE ENCUENTRAN REGISTRADAS. No se insertó nada.');
                    END IF;
                ELSEIF p_existentes = 0 THEN
                    SET p_result = CONCAT('Fact_Opiniones: ', p_insertadas, ' fila(s) insertada(s).');
                ELSE
                    SET p_result = CONCAT('Fact_Opiniones: ', p_insertadas, ' fila(s) insertada(s); ',
                                          p_existentes, ' SE ENCUENTRAN REGISTRADAS.');
                END IF;
            END IF;
        END IF;
    END IF;
END$$

DELIMITER ;

-- ---------------------------------------------------------------------
-- Permiso del usuario del Worker: solo EXECUTE sobre el procedimiento (SQL SECURITY DEFINER).
-- No tiene INSERT/UPDATE/DELETE directo sobre Fact_Opiniones.
-- ---------------------------------------------------------------------
GRANT EXECUTE ON PROCEDURE SistemaOpinionesDW.usp_LoadFactOpiniones TO 'etl_loader'@'localhost';
FLUSH PRIVILEGES;

-- Comprobación: debe aparecer usp_LoadFactOpiniones y su permiso EXECUTE.
SELECT ROUTINE_NAME AS procedimiento, CREATED AS creado
FROM information_schema.ROUTINES
WHERE ROUTINE_SCHEMA = 'SistemaOpinionesDW' AND ROUTINE_TYPE = 'PROCEDURE' AND ROUTINE_NAME = 'usp_LoadFactOpiniones';
SHOW GRANTS FOR 'etl_loader'@'localhost';
