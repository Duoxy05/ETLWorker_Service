using System.Globalization;
using ETLWorker.Application.Services;
using ETLWorker.Application.Settings;
using ETLWorker.Domain.Entities;

namespace ETLWorker.Application.Facts;

/// <summary>
/// Convierte una fila cruda del staging (todo texto) en una fila de hechos: normaliza IDs, fecha y puntaje y calcula
/// los dos sentimientos. No descarta filas por referencias huérfanas (cliente o producto inexistentes): esas se
/// resuelven con los miembros especiales (-1, -2) dentro del procedimiento. Solo se rechaza lo que impide identificar
/// la opinión (sin IdOrigen) o asignarle una fuente.
/// </summary>
public sealed class FactOpinionBuilder(SentimentAnalyzer analyzer)
{
    private const int MaxIdOrigen = 20;     // Fact_Opiniones.IdOrigen        VARCHAR(20)
    private const int MaxCanal = 20;        // Dim_Fuente.Canal               VARCHAR(20)
    private const int MaxPlataforma = 30;   // Dim_Fuente.Plataforma          VARCHAR(30)

    public (FactOpinionRow? Row, string? Reason) Build(RawOpinion raw, FuenteMapOptions source)
    {
        var idOrigen = Clean(raw.IdOrigen);
        if (idOrigen is null) return (null, "IdOrigen vacío: no se puede identificar la opinión.");
        if (idOrigen.Length > MaxIdOrigen) return (null, $"IdOrigen '{idOrigen}' excede {MaxIdOrigen} caracteres.");

        var canal = source.Canal.Trim();
        var plataforma = Clean(source.Plataforma) ?? Clean(raw.PlataformaRaw);
        if (plataforma is null) return (null, "Plataforma vacía: no se puede asignar la fuente (Dim_Fuente).");
        if (canal.Length > MaxCanal || plataforma.Length > MaxPlataforma)
            return (null, $"Canal/Plataforma '{canal}/{plataforma}' exceden el largo permitido.");

        var puntaje = ParsePuntaje(raw.PuntajeRaw);
        var texto = analyzer.AnalyzeText(raw.ComentarioRaw);
        var oficial = analyzer.Official(puntaje, raw.ClasificacionRaw, texto);

        // Texto y sentimiento oficial opuestos (uno positivo y el otro negativo).
        var noCoincide = oficial != texto && oficial != SentimentIds.Neutra && texto != SentimentIds.Neutra;

        var row = new FactOpinionRow(
            IdOrigen: idOrigen,
            Canal: canal,
            Plataforma: plataforma,
            IdClienteOrigen: Truncate(Clean(raw.IdClienteRaw), 20),
            IdCliente: ResolveId(Clean(raw.IdClienteRaw)),
            IdProductoOrigen: Truncate(Clean(raw.IdProductoRaw), 20),
            IdProducto: ResolveId(Clean(raw.IdProductoRaw)),
            Fecha: DateTime.TryParseExact(Clean(raw.FechaRaw), "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out var fecha)
                ? fecha
                : null,
            Puntaje: puntaje,
            IdSentimiento: oficial,
            IdSentimientoTexto: texto,
            TextoNoCoincide: noCoincide,
            Comentario: Clean(raw.ComentarioRaw));

        return (row, null);
    }

    /// <summary>null = vacío en el origen; 0 = formato no reconocido; &gt;0 = ID del catálogo.</summary>
    private static int? ResolveId(string? raw)
    {
        if (raw is null) return null;
        return IdNormalizer.TryNormalize(raw, out var id) && id > 0 ? id : 0;
    }

    /// <summary>Puntaje válido entre 1 y 5 (CHECK de Fact_Opiniones). Fuera de rango o vacío = sin puntaje.</summary>
    private static decimal? ParsePuntaje(string? raw) =>
        decimal.TryParse(Clean(raw), NumberStyles.Number, CultureInfo.InvariantCulture, out var p) && p is >= 1m and <= 5m
            ? Math.Round(p, 2)
            : null;

    private static string? Clean(string? value) => string.IsNullOrWhiteSpace(value) ? null : value.Trim();

    private static string? Truncate(string? value, int max) => value is { Length: > 0 } && value.Length > max ? value[..max] : value;
}
