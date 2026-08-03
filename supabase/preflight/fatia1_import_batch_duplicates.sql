-- Executar somente em homologacao antes de aplicar a migration da Fatia 1.
-- A migration interrompe se esta consulta retornar qualquer linha.
SELECT id, started_at, file_name, file_hash
FROM public.import_batches
WHERE status = 'running'
ORDER BY started_at, id;

SELECT data_source_id, file_hash, COUNT(*) AS occurrences,
       ARRAY_AGG(id ORDER BY started_at) AS batch_ids
FROM public.import_batches
WHERE file_hash IS NOT NULL
GROUP BY data_source_id, file_hash
HAVING COUNT(*) > 1
ORDER BY occurrences DESC, data_source_id, file_hash;
