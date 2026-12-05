-- =====================================================================
-- 07_dw_hechos.sql   (MySQL 8)
-- Tabla de hechos Fact_Opiniones, bitácora de la carga de hechos y permisos del cargador.
--
-- Fact_Opiniones se crea con IF NOT EXISTS: si ya la tienes de la tarea de Modelado (misma estructura)
-- este script no la toca. ANTES de ejecutar el Worker revisa su estructura con  DESCRIBE Fact_Opiniones;
-- (debe tener las 13 columnas de abajo).
-- Ejecutar como administrador (root) DESPUÉS de 03 y 04 (dimensiones y procedimientos de dimensiones).
-- =====================================================================
USE SistemaOpinionesDW;

-- Una fila = una opinión. Las claves foráneas apuntan a las dimensiones (incluidos los miembros especiales).
CREATE TABLE IF NOT EXISTS Fact_Opiniones (
    IdOpinion          INT           NOT NULL AUTO_INCREMENT,
    IdCliente          INT           NOT NULL,
    IdFuente           INT           NOT NULL,
    IdProducto         INT           NOT NULL,
    IdFecha            INT           NOT NULL,
    IdSentimiento      TINYINT       NOT NULL,   -- clasificación OFICIAL (por puntaje / clasificación / texto)
    IdSentimientoTexto TINYINT       NOT NULL,   -- sentimiento detectado en el TEXTO
    Puntaje            DECIMAL(3,2)  NULL,       -- NULL en redes sociales (no traen puntaje)
    TextoNoCoincide    BOOLEAN       NOT NULL DEFAULT FALSE,
    IdOrigen           VARCHAR(20)   NOT NULL,   -- ID de la opinión en la fuente (rastreo hasta el archivo original)
    IdClienteOrigen    VARCHAR(20)   NULL,
    IdProductoOrigen   VARCHAR(20)   NULL,
    Comentario         TEXT          NULL,
    PRIMARY KEY (IdOpinion),
    UNIQUE KEY uq_fact_fuente_origen (IdFuente, IdOrigen),          -- impide cargar dos veces la misma opinión
    CONSTRAINT ck_fact_puntaje CHECK (Puntaje IS NULL OR Puntaje BETWEEN 1 AND 5),
    CONSTRAINT fk_fact_cliente   FOREIGN KEY (IdCliente)          REFERENCES Dim_Cliente (IdCliente),
    CONSTRAINT fk_fact_fuente    FOREIGN KEY (IdFuente)           REFERENCES Dim_Fuente (IdFuente),
    CONSTRAINT fk_fact_producto  FOREIGN KEY (IdProducto)         REFERENCES Dim_Producto (IdProducto),
    CONSTRAINT fk_fact_fecha     FOREIGN KEY (IdFecha)            REFERENCES Dim_Fecha (IdFecha),
    CONSTRAINT fk_fact_sent      FOREIGN KEY (IdSentimiento)      REFERENCES Dim_Sentimiento (IdSentimiento),
    CONSTRAINT fk_fact_sent_txt  FOREIGN KEY (IdSentimientoTexto) REFERENCES Dim_Sentimiento (IdSentimiento)
) ENGINE=InnoDB;

-- Bitácora: una fila por ejecución de la carga de hechos (trazabilidad y evidencia).
DROP TABLE IF EXISTS etl_carga_hechos;
CREATE TABLE etl_carga_hechos (
    Id             BIGINT        NOT NULL AUTO_INCREMENT,
    LoteId         CHAR(36)      NOT NULL,
    Hecho          VARCHAR(30)   NOT NULL,
    Estado         VARCHAR(10)   NOT NULL,   -- OK | ERROR
    FilasLeidas    BIGINT        NOT NULL,   -- filas del último lote de los tres staging
    Rechazadas     BIGINT        NOT NULL,   -- sin IdOrigen / sin plataforma / repetidas en el lote
    Insertadas     BIGINT        NOT NULL,   -- opiniones nuevas insertadas en el hecho
    YaRegistradas  BIGINT        NOT NULL,   -- opiniones que ya existían: no se tocan ("solo lo necesario")
    CodigoRetorno  INT           NOT NULL,   -- 0 insertó | 1 ya registradas | 2 sin filas | 3 dimensiones incompletas | -1 error
    DuracionMs     BIGINT        NOT NULL,
    Mensaje        VARCHAR(1000) NULL,       -- p_result del procedimiento
    FechaRegistro  DATETIME(3)   NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
    PRIMARY KEY (Id),
    KEY ix_carga_hechos_lote (LoteId)
) ENGINE=InnoDB;

-- El cargador solo agrega INSERT sobre su bitácora de hechos. En la tabla de hechos NO tiene permisos directos:
-- escribe a través del procedimiento (EXECUTE se otorga en 08_procedimiento_hechos.sql).
GRANT INSERT ON SistemaOpinionesDW.etl_carga_hechos TO 'etl_loader'@'localhost';
FLUSH PRIVILEGES;

SHOW GRANTS FOR 'etl_loader'@'localhost';
DESCRIBE Fact_Opiniones;
