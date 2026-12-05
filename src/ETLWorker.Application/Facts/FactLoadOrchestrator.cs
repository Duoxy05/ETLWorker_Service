using System.Diagnostics;
using ETLWorker.Application.Abstractions;
using ETLWorker.Application.Settings;
using ETLWorker.Domain.Entities;
using ETLWorker.Domain.Enums;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;

namespace ETLWorker.Application.Facts;

/// <summary>
/// Carga Fact_Opiniones. Garantiza que solo se cargue lo necesario:
///  1) lee del staging únicamente el último lote de cada fuente (no el historial);
///  2) descarta lo que no se puede identificar (sin IdOrigen, sin plataforma) y las repetidas dentro del lote;
///  3) el procedimiento exige que las dimensiones estén completas antes de insertar nada;
///  4) el procedimiento omite las opiniones que ya existen (clave IdFuente + IdOrigen): repetir la carga no duplica.
/// </summary>
public sealed class FactLoadOrchestrator(
    IStagedOpinionReader reader,
    IFactRepository repository,
    FactOpinionBuilder builder,
    IOptions<EtlOptions> options,
    ILogger<FactLoadOrchestrator> logger)
{
    private const string Hecho = "Fact_Opiniones";

    public async Task<FactLoadSummary> RunAsync(CancellationToken ct)
    {
        var loteId = Guid.NewGuid();
        var sw = Stopwatch.StartNew();
        long read = 0;
        long rejected = 0;
        FactLoadSummary summary;

        logger.LogInformation("=== Inicio de carga de hechos ({Hecho}). Lote {LoteId} ===", Hecho, loteId);

        try
        {
            var rows = new List<FactOpinionRow>();
            var keys = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

            foreach (var source in options.Value.Facts.Fuentes)
            {
                long sourceRead = 0;
                long sourceRejected = 0;

                await foreach (var raw in reader.ReadLatestBatchAsync(source.StagingTable!, ct))
                {
                    sourceRead++;
                    var (row, reason) = builder.Build(raw, source);

                    if (row is null)
                    {
                        sourceRejected++;
                        logger.LogWarning("[{Hecho}] {Tabla} fila {Fila} rechazada: {Motivo}", Hecho, source.StagingTable, raw.NumeroFila, reason);
                        continue;
                    }

                    if (!keys.Add($"{row.Canal}|{row.Plataforma}|{row.IdOrigen}"))
                    {
                        sourceRejected++;
                        logger.LogWarning("[{Hecho}] {Tabla} fila {Fila} rechazada: IdOrigen '{Id}' repetido en el lote.", Hecho, source.StagingTable, raw.NumeroFila, row.IdOrigen);
                        continue;
                    }

                    rows.Add(row);
                }

                logger.LogInformation("[{Hecho}] {Tabla}: {Leidas} filas del último lote, {Rechazadas} rechazadas.",
                    Hecho, source.StagingTable, sourceRead, sourceRejected);
                read += sourceRead;
                rejected += sourceRejected;
            }

            logger.LogInformation(
                "[{Hecho}] Candidatas a cargar: {N}. El procedimiento inserta solo las que aún no existen (IdFuente + IdOrigen).",
                Hecho, rows.Count);

            var load = await repository.LoadFactOpinionesAsync(rows, ct);
            sw.Stop();

            // Código 2 = no llegó ninguna fila: el staging está vacío (¿se ejecutó la extracción?).
            var estado = load.ReturnCode == 2 ? LoadStatus.Error : LoadStatus.Ok;
            var mensaje = load.Message ?? "El staging no tiene filas para cargar: ejecute la extracción.";
            summary = new FactLoadSummary(Hecho, estado, read, rejected, load.Inserted, load.AlreadyRegistered, load.ReturnCode, sw.ElapsedMilliseconds, mensaje);

            if (estado == LoadStatus.Ok)
                logger.LogInformation(
                    "[{Hecho}] OK (código {Codigo}): leídas={Leidas}, rechazadas={Rechazadas}, insertadas={Ins}, ya registradas={Reg}, {Ms} ms. {Mensaje}",
                    Hecho, summary.CodigoRetorno, summary.FilasLeidas, summary.Rechazadas, summary.Insertadas, summary.YaRegistradas, summary.DuracionMs, mensaje);
            else
                logger.LogError("[{Hecho}] ERROR (código {Codigo}): {Mensaje}", Hecho, summary.CodigoRetorno, mensaje);
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested)
        {
            throw;
        }
        catch (Exception ex)
        {
            sw.Stop();
            logger.LogError(ex, "[{Hecho}] Falló la carga (el procedimiento revirtió la transacción): {Mensaje}", Hecho, ex.Message);
            summary = new FactLoadSummary(Hecho, LoadStatus.Error, read, rejected, 0, 0, -1, sw.ElapsedMilliseconds, ex.Message);
        }

        try
        {
            await repository.SaveRunAsync(loteId, summary, ct);
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            logger.LogWarning(ex, "[{Hecho}] No se pudo guardar el resumen en etl_carga_hechos.", Hecho);
        }

        logger.LogInformation("=== Fin de carga de hechos. Lote {LoteId}: {Estado}, {Ins} insertadas, {Reg} ya registradas, {Ms} ms ===",
            loteId, summary.Estado, summary.Insertadas, summary.YaRegistradas, summary.DuracionMs);
        return summary;
    }
}
