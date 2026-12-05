using ETLWorker.Domain.Entities;

namespace ETLWorker.Application.Abstractions;

/// <summary>Lee de una tabla staging solo el lote vigente (el más reciente), no todo el historial.</summary>
public interface IStagedOpinionReader
{
    IAsyncEnumerable<RawOpinion> ReadLatestBatchAsync(string stagingTable, CancellationToken cancellationToken);
}

/// <summary>
/// Escritura de la tabla de hechos mediante el procedimiento almacenado usp_LoadFactOpiniones.
/// El procedimiento carga solo lo necesario: omite las opiniones que ya existen (IdFuente + IdOrigen).
/// </summary>
public interface IFactRepository
{
    Task<LoadResult> LoadFactOpinionesAsync(IReadOnlyList<FactOpinionRow> rows, CancellationToken cancellationToken);
    Task SaveRunAsync(Guid loteId, FactLoadSummary summary, CancellationToken cancellationToken);
}
