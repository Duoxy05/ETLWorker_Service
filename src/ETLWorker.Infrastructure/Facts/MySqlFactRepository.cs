using System.Data;
using System.Globalization;
using System.Text.Json;
using System.Text.Json.Serialization;
using ETLWorker.Application.Abstractions;
using ETLWorker.Domain.Entities;
using ETLWorker.Infrastructure.Dimensions;
using Microsoft.Extensions.Configuration;
using MySqlConnector;

namespace ETLWorker.Infrastructure.Facts;

/// <summary>
/// Carga Fact_Opiniones llamando al procedimiento almacenado usp_LoadFactOpiniones (CommandType.StoredProcedure),
/// con el mismo contrato que los procedimientos de las dimensiones: un parámetro de entrada con todas las filas en
/// JSON (p_filas) y cuatro de salida (p_insertadas, p_existentes, p_codigo, p_result).
///
/// Códigos de retorno: 0 insertó, 1 todo ya estaba registrado, 2 sin filas,
///                    -1 error (el procedimiento hizo ROLLBACK), 3 dimensiones incompletas (no insertó nada).
/// </summary>
public sealed class MySqlFactRepository(IConfiguration configuration) : IFactRepository
{
    private const string Procedure = "usp_LoadFactOpiniones";

    // Los valores nulos no se escriben: la columna correspondiente de JSON_TABLE queda en NULL.
    private static readonly JsonSerializerOptions JsonOptions = new()
    {
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull
    };

    public async Task<LoadResult> LoadFactOpinionesAsync(IReadOnlyList<FactOpinionRow> rows, CancellationToken ct)
    {
        if (rows.Count == 0) return LoadResult.Empty;

        var json = JsonSerializer.Serialize(rows.Select(r => new
        {
            r.IdOrigen, r.Canal, r.Plataforma,
            r.IdClienteOrigen, r.IdCliente, r.IdProductoOrigen, r.IdProducto,
            Fecha = r.Fecha?.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture),
            r.Puntaje, r.IdSentimiento, r.IdSentimientoTexto,
            TextoNoCoincide = r.TextoNoCoincide ? 1 : 0,
            r.Comentario
        }).ToList(), JsonOptions);

        await using var conn = await DwConnection.OpenAsync(configuration, ct);
        await using var cmd = new MySqlCommand(Procedure, conn) { CommandType = CommandType.StoredProcedure };

        cmd.Parameters.Add(new MySqlParameter("p_filas", MySqlDbType.LongText) { Value = json });
        var pInsertadas = new MySqlParameter("p_insertadas", MySqlDbType.Int32) { Direction = ParameterDirection.Output };
        var pExistentes = new MySqlParameter("p_existentes", MySqlDbType.Int32) { Direction = ParameterDirection.Output };
        var pCodigo = new MySqlParameter("p_codigo", MySqlDbType.Int32) { Direction = ParameterDirection.Output };
        var pResult = new MySqlParameter("p_result", MySqlDbType.VarChar, 500) { Direction = ParameterDirection.Output };
        cmd.Parameters.Add(pInsertadas);
        cmd.Parameters.Add(pExistentes);
        cmd.Parameters.Add(pCodigo);
        cmd.Parameters.Add(pResult);

        await cmd.ExecuteNonQueryAsync(ct);

        var codigo = Convert.ToInt32(pCodigo.Value, CultureInfo.InvariantCulture);
        var mensaje = pResult.Value as string;

        // -1: error con ROLLBACK. 3: las dimensiones no están completas (el procedimiento no insertó nada).
        if (codigo is < 0 or 3)
            throw new InvalidOperationException($"{Procedure} devolvió código {codigo}: {mensaje}");

        return new LoadResult(
            Convert.ToInt64(pInsertadas.Value, CultureInfo.InvariantCulture),
            Convert.ToInt64(pExistentes.Value, CultureInfo.InvariantCulture),
            codigo,
            mensaje);
    }

    public async Task SaveRunAsync(Guid loteId, FactLoadSummary s, CancellationToken ct)
    {
        await using var conn = await DwConnection.OpenAsync(configuration, ct);
        await using var cmd = new MySqlCommand(
            "INSERT INTO etl_carga_hechos (LoteId,Hecho,Estado,FilasLeidas,Rechazadas,Insertadas,YaRegistradas,CodigoRetorno,DuracionMs,Mensaje) " +
            "VALUES (@lote,@hecho,@est,@fl,@re,@ins,@reg,@cod,@du,@msg)", conn);
        cmd.Parameters.AddWithValue("@lote", loteId.ToString());
        cmd.Parameters.AddWithValue("@hecho", s.Hecho);
        cmd.Parameters.AddWithValue("@est", s.Estado.ToString().ToUpperInvariant());
        cmd.Parameters.AddWithValue("@fl", s.FilasLeidas);
        cmd.Parameters.AddWithValue("@re", s.Rechazadas);
        cmd.Parameters.AddWithValue("@ins", s.Insertadas);
        cmd.Parameters.AddWithValue("@reg", s.YaRegistradas);
        cmd.Parameters.AddWithValue("@cod", s.CodigoRetorno);
        cmd.Parameters.AddWithValue("@du", s.DuracionMs);
        cmd.Parameters.AddWithValue("@msg", (object?)(s.Mensaje is { Length: > 1000 } ? s.Mensaje[..1000] : s.Mensaje) ?? DBNull.Value);
        await cmd.ExecuteNonQueryAsync(ct);
    }
}
