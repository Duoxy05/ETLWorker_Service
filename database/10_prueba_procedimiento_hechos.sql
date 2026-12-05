-- =====================================================================
-- 10_prueba_procedimiento_hechos.sql
-- Prueba manual de usp_LoadFactOpiniones desde MySQL, con los casos de la actividad:
-- registro que ya existe, registro nuevo, "solo lo necesario", dimensiones incompletas y error con ROLLBACK.
-- Para cada prueba selecciona su CALL junto con el SELECT que lo sigue y presiona Ctrl+Shift+Enter
-- (así ambos corren en la misma conexión y las variables @ existen).
-- Requiere que la carga de hechos ya se haya ejecutado (900 filas) y se corre como root.
-- =====================================================================
USE SistemaOpinionesDW;

SELECT COUNT(*) AS filas_antes FROM Fact_Opiniones;     -- 900

-- ---------------------------------------------------------------------
-- PRUEBA 1: la opinión ya existe (encuesta 1) -> no se inserta, código 1.
-- Esperado: 0 insertadas, 1 ya registrada, código 1, "LA FILA SE ENCUENTRA REGISTRADA".
-- ---------------------------------------------------------------------
CALL usp_LoadFactOpiniones(
    '[{"IdOrigen":"1","Canal":"Encuesta","Plataforma":"EncuestaInterna","IdCliente":8537,"IdProducto":366,
    "Fecha":"2025-07-15","Puntaje":3,"IdSentimiento":2,"IdSentimientoTexto":2,"TextoNoCoincide":0,"Comentario":"Prueba"}]',
    @insertadas, @existentes, @codigo, @mensaje);
SELECT @insertadas AS insertadas, @existentes AS ya_registradas, @codigo AS codigo, @mensaje AS mensaje;

-- ---------------------------------------------------------------------
-- PRUEBA 2: opinión NUEVA de un cliente y producto del catálogo -> se inserta.
-- Esperado: 1 insertada, 0 ya registradas, código 0, "1 fila(s) insertada(s)".
-- ---------------------------------------------------------------------
CALL usp_LoadFactOpiniones(
    '[{"IdOrigen":"PRUEBA-001","Canal":"Web","Plataforma":"Sitio web","IdClienteOrigen":"C007","IdCliente":7,"IdProductoOrigen":"P016",
    "IdProducto":16,"Fecha":"2025-01-15","Puntaje":5,"IdSentimiento":1,"IdSentimientoTexto":1,"TextoNoCoincide":0,"Comentario":"Registro de prueba"}]',
    @insertadas, @existentes, @codigo, @mensaje);
SELECT @insertadas AS insertadas, @existentes AS ya_registradas, @codigo AS codigo, @mensaje AS mensaje;
SELECT IdOpinion, IdCliente, IdFuente, IdProducto, IdFecha, IdSentimiento, Puntaje, IdOrigen FROM Fact_Opiniones WHERE IdOrigen = 'PRUEBA-001';

-- ---------------------------------------------------------------------
-- PRUEBA 3: la misma opinión otra vez -> "solo lo necesario": no se duplica, código 1.
-- Esperado: 0 insertadas, 1 ya registrada, código 1.
-- ---------------------------------------------------------------------
CALL usp_LoadFactOpiniones(
    '[{"IdOrigen":"PRUEBA-001","Canal":"Web","Plataforma":"Sitio web","IdCliente":7,"IdProducto":16,"Fecha":"2025-01-15","Puntaje":5,
    "IdSentimiento":1,"IdSentimientoTexto":1,"TextoNoCoincide":0,"Comentario":"Registro de prueba"}]',
    @insertadas, @existentes, @codigo, @mensaje);
SELECT @insertadas AS insertadas, @existentes AS ya_registradas, @codigo AS codigo, @mensaje AS mensaje;

-- ---------------------------------------------------------------------
-- PRUEBA 4: una nueva y una repetida en la misma llamada -> inserta SOLO la nueva.
-- Esperado: 1 insertada, 1 ya registrada, código 0.
-- ---------------------------------------------------------------------
CALL usp_LoadFactOpiniones(
    '[{"IdOrigen":"PRUEBA-001","Canal":"Web","Plataforma":"Sitio web","IdCliente":7,"IdProducto":16,"Fecha":"2025-01-15","Puntaje":5,
    "IdSentimiento":1,"IdSentimientoTexto":1,"TextoNoCoincide":0,"Comentario":"repetida"},
      {"IdOrigen":"PRUEBA-002","Canal":"Red social","Plataforma":"Instagram","IdProducto":99999,"Fecha":"2030-01-01","IdSentimiento":2,
      "IdSentimientoTexto":2,"TextoNoCoincide":0,"Comentario":"sin cliente, producto inexistente y fecha fuera del calendario"}]',
    @insertadas, @existentes, @codigo, @mensaje);
SELECT @insertadas AS insertadas, @existentes AS ya_registradas, @codigo AS codigo, @mensaje AS mensaje;
-- Miembros especiales: la fila PRUEBA-002 debe quedar con IdCliente -1, IdProducto -1 e IdFecha -1.
SELECT IdOpinion, IdCliente, IdProducto, IdFecha, IdOrigen FROM Fact_Opiniones WHERE IdOrigen = 'PRUEBA-002';

-- ---------------------------------------------------------------------
-- PRUEBA 5: PRECONDICIÓN. La fuente TikTok no existe en Dim_Fuente -> dimensiones incompletas, no inserta nada.
-- Esperado: 0, 0, código 3, "DIMENSIONES INCOMPLETAS ... Cargue primero las dimensiones".
-- ---------------------------------------------------------------------
CALL usp_LoadFactOpiniones(
    '[{"IdOrigen":"PRUEBA-003","Canal":"Red social","Plataforma":"TikTok","IdCliente":7,"IdProducto":16,"Fecha":"2025-01-15",
    "IdSentimiento":1,"IdSentimientoTexto":1,"TextoNoCoincide":0,"Comentario":"fuente inexistente"}]',
    @insertadas, @existentes, @codigo, @mensaje);
SELECT @insertadas AS insertadas, @existentes AS ya_registradas, @codigo AS codigo, @mensaje AS mensaje;

-- ---------------------------------------------------------------------
-- PRUEBA 6: ERROR controlado. Puntaje 9 viola el CHECK (1 a 5) -> ROLLBACK, código -1, no se guarda nada.
-- Esperado: 0, 0, código -1, "ERROR - Check constraint ... is violated", y el conteo sigue igual.
-- ---------------------------------------------------------------------
CALL usp_LoadFactOpiniones(
    '[{"IdOrigen":"PRUEBA-004","Canal":"Web","Plataforma":"Sitio web","IdCliente":7,"IdProducto":16,"Fecha":"2025-01-15","Puntaje":9,
    "IdSentimiento":1,"IdSentimientoTexto":1,"TextoNoCoincide":0,"Comentario":"puntaje inválido"}]',
    @insertadas, @existentes, @codigo, @mensaje);
SELECT @insertadas AS insertadas, @existentes AS ya_registradas, @codigo AS codigo, @mensaje AS mensaje;
SELECT COUNT(*) AS filas_despues_de_las_pruebas FROM Fact_Opiniones;   -- 902 (900 + PRUEBA-001 + PRUEBA-002)

-- ---------------------------------------------------------------------
-- LIMPIEZA (obligatoria): borra las filas de prueba para que los conteos vuelvan a 900.
-- ---------------------------------------------------------------------
DELETE FROM Fact_Opiniones WHERE IdOrigen LIKE 'PRUEBA-%';
SELECT COUNT(*) AS filas_final FROM Fact_Opiniones;     -- 900
