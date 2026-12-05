using ETLWorker.Application.Settings;
using ETLWorker.Domain.Entities;
using Microsoft.Extensions.Options;

namespace ETLWorker.Application.Facts;

/// <summary>
/// Reglas de sentimiento del modelo (tarea de Modelado):
///  - Sentimiento OFICIAL: sale del puntaje (4 o 5 Positiva, 3 Neutra, 1 o 2 Negativa). Si no hay puntaje se usa la
///    clasificación de la fuente y, si tampoco existe (redes sociales), el análisis del texto.
///  - Sentimiento POR TEXTO: lista de palabras clave. Se busca primero lo negativo, luego lo neutro y al final lo
///    positivo, porque frases como "no lo recomiendo" o "ni malo ni excelente" contienen palabras de otro signo.
/// </summary>
public sealed class SentimentAnalyzer
{
    private readonly string[] _negativas;
    private readonly string[] _neutras;
    private readonly string[] _positivas;

    public SentimentAnalyzer(IOptions<EtlOptions> options)
    {
        var palabras = options.Value.Facts.Palabras;
        _negativas = Normalize(palabras.Negativas);
        _neutras = Normalize(palabras.Neutras);
        _positivas = Normalize(palabras.Positivas);
    }

    /// <summary>Sentimiento detectado en el texto. Sin coincidencias = Neutra.</summary>
    public int AnalyzeText(string? text)
    {
        if (string.IsNullOrWhiteSpace(text)) return SentimentIds.Neutra;

        var t = text.ToLowerInvariant();
        if (_negativas.Any(w => t.Contains(w, StringComparison.Ordinal))) return SentimentIds.Negativa;
        if (_neutras.Any(w => t.Contains(w, StringComparison.Ordinal))) return SentimentIds.Neutra;
        if (_positivas.Any(w => t.Contains(w, StringComparison.Ordinal))) return SentimentIds.Positiva;
        return SentimentIds.Neutra;
    }

    /// <summary>Sentimiento oficial: puntaje, luego clasificación de la fuente, luego texto.</summary>
    public int Official(decimal? puntaje, string? clasificacion, int textSentiment)
    {
        if (puntaje is { } p)
            return p >= 4m ? SentimentIds.Positiva : p <= 2m ? SentimentIds.Negativa : SentimentIds.Neutra;

        var c = clasificacion?.Trim().ToLowerInvariant() ?? string.Empty;
        if (c.StartsWith("pos", StringComparison.Ordinal)) return SentimentIds.Positiva;
        if (c.StartsWith("neu", StringComparison.Ordinal)) return SentimentIds.Neutra;
        if (c.StartsWith("neg", StringComparison.Ordinal)) return SentimentIds.Negativa;
        return textSentiment;
    }

    private static string[] Normalize(IEnumerable<string> words) =>
        words.Where(w => !string.IsNullOrWhiteSpace(w))
             .Select(w => w.Trim().ToLowerInvariant())
             .Distinct()
             .ToArray();
}
