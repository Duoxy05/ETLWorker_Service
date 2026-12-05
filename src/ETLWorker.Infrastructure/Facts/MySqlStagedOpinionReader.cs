using System.Data.Common;
using System.Runtime.CompilerServices;
using ETLWorker.Application.Abstractions;
using ETLWorker.Application.Services;
using ETLWorker.Domain.Entities;
using ETLWorker.Infrastructure.Dimensions;
using Microsoft.Extensions.Configuration;
using MySqlConnector;

namespace ETLWorker.Infrastructure.Facts;

/// <summary>
/// Lee de una tabla staging SOLO el lote más reciente (WHERE LoteId = último) y únicamente las columnas que
/// necesita el hecho. Usa el usuario etl_loader, que tiene SELECT sobre los tres staging.
/// </summary>
public sealed class MySqlStagedOpinionReader(IConfiguration configuration) : IStagedOpinionReader
{
    public async IAsyncEnumerable<RawOpinion> ReadLatestBatchAsync(
        string stagingTable, [EnumeratorCancellation] CancellationToken cancellationToken)
    {
        // El nombre de tabla no se puede parametrizar: se valida contra ^stg_[a-z0-9_]+$ (anti inyección SQL).
        if (!StagingTableName.IsValid(stagingTable))
            throw new ArgumentException($"Nombre de tabla de staging no permitido: '{stagingTable}'.", nameof(stagingTable));

        await using var conn = await DwConnection.OpenAsync(configuration, cancellationToken);
        await using var cmd = new MySqlCommand(
            "SELECT Fuente, NumeroFila, IdOrigen, IdClienteRaw, IdProductoRaw, FechaRaw, ComentarioRaw, PuntajeRaw, ClasificacionRaw, PlataformaRaw " +
            $"FROM `{stagingTable}` " +
            $"WHERE LoteId = (SELECT LoteId FROM `{stagingTable}` ORDER BY Id DESC LIMIT 1) " +
            "ORDER BY NumeroFila", conn);
        await using var reader = await cmd.ExecuteReaderAsync(cancellationToken);

        while (await reader.ReadAsync(cancellationToken))
        {
            yield return new RawOpinion
            {
                Fuente = reader.GetString(0),
                NumeroFila = reader.GetInt32(1),
                IdOrigen = Text(reader, 2),
                IdClienteRaw = Text(reader, 3),
                IdProductoRaw = Text(reader, 4),
                FechaRaw = Text(reader, 5),
                ComentarioRaw = Text(reader, 6),
                PuntajeRaw = Text(reader, 7),
                ClasificacionRaw = Text(reader, 8),
                PlataformaRaw = Text(reader, 9)
            };
        }
    }

    private static string? Text(DbDataReader reader, int ordinal) =>
        reader.IsDBNull(ordinal) ? null : reader.GetString(ordinal);
}
