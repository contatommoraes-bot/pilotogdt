
ALTER TABLE public.raw_attendances
  ADD COLUMN attendance_hash text;

-- Backfill defensivo (tabela está vazia, mas garante consistência se houver dados)
UPDATE public.raw_attendances
SET attendance_hash = encode(
  digest(
    coalesce(registration_date::text,'') || '|' ||
    coalesce(upper(trim(technician_name_original)),'') || '|' ||
    coalesce(upper(trim(contract_number)),'') || '|' ||
    coalesce(upper(trim(work_order)),'') || '|' ||
    coalesce(upper(trim(destination_address)),'') || '|' ||
    coalesce(start_time::text,'') || '|' ||
    coalesce(end_time::text,''),
    'sha256'
  ),
  'hex'
)
WHERE attendance_hash IS NULL;

ALTER TABLE public.raw_attendances
  ALTER COLUMN attendance_hash SET NOT NULL;

CREATE UNIQUE INDEX uq_raw_attendances_attendance_hash
  ON public.raw_attendances (attendance_hash);

COMMENT ON COLUMN public.raw_attendances.attendance_hash IS
'SHA-256 hex de: registration_date | UPPER(TRIM(technician_name_original)) | UPPER(TRIM(contract_number)) | UPPER(TRIM(work_order)) | UPPER(TRIM(destination_address)) | start_time | end_time. Usado para deduplicação na importação — registros com hash já existente são ignorados.';
