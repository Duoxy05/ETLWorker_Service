using ETLWorker.Domain.Enums;

namespace ETLWorker.Domain.Entities;

/// <summary>IDs de Dim_Sentimiento (los fija el modelo: las consultas dependen de ellos).</summary>
public static class SentimentIds
{
    public const int Positiva = 1;
    public const int Neutra = 2;
    public const int Negativa = 3;
}

/// <summary>
/// Una fila de Fact_Opiniones lista para enviarse al procedimiento almacenado. El Worker deja listos los
/// datos (IDs normalizados, fecha, puntaje y los dos sentimientos); las claves de las dimensiones
/// (cliente, producto, fecha y fuente) las resuelve el procedimiento, que es quien conoce las dimensiones.
/// IdCliente / IdProducto: null = el origen venía vacío; 0 = formato no reconocido.
/// </summary>
public sealed record FactOpinionRow(
    string IdOrigen, string Canal, string Plataforma,
    string? IdClienteOrigen, int? IdCliente,
    string? IdProductoOrigen, int? IdProducto,
    DateTime? Fecha, decimal? Puntaje,
    int IdSentimiento, int IdSentimientoTexto, bool TextoNoCoincide,
    string? Comentario);

/// <summary>Resultado de la carga de hechos de una ejecución (una fila de etl_carga_hechos).</summary>
public sealed record FactLoadSummary(
    string Hecho, LoadStatus Estado,
    long FilasLeidas, long Rechazadas, long Insertadas, long YaRegistradas, int CodigoRetorno,
    long DuracionMs, string? Mensaje);
