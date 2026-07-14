
-- =====================================================================
-- Admin / Técnicos e Vínculos — Migração 1 de 2 (Schema aditivo)
--
-- Objetivo: adicionar colunas administrativas a public.technicians sem
-- tocar em normalized_name, sem alterar policies e sem alterar grants.
-- Hardening, RPCs e revogações vão na Migração 2.
--
-- Baseline snapshot (para rollback preciso; ver plano v3 §12):
--   ACL atual public.technicians:
--     postgres=arwdDxtm/postgres
--     anon=arwdDxtm/postgres
--     authenticated=arwdDxtm/postgres
--     service_role=arwdDxtm/postgres
--   Policies:
--     technicians_select_scope   SELECT  is_management(auth.uid()) OR can_see_technician(auth.uid(), id)
--     technicians_insert_import  INSERT  WITH CHECK (can_perform_action('import', auth.uid()))
--     technicians_update_manage_base UPDATE can_see_technician(...) AND (manage_base OR import)
--     technicians_delete_admin   DELETE  is_admin(auth.uid())
-- =====================================================================

ALTER TABLE public.technicians
  ADD COLUMN IF NOT EXISTS login                text NULL,
  ADD COLUMN IF NOT EXISTS segmento             text NULL,
  ADD COLUMN IF NOT EXISTS operational_area_id  uuid NULL,
  ADD COLUMN IF NOT EXISTS active               boolean NOT NULL DEFAULT true,
  ADD COLUMN IF NOT EXISTS notes                text NULL,
  ADD COLUMN IF NOT EXISTS registration_source  text NOT NULL DEFAULT 'legacy',
  ADD COLUMN IF NOT EXISTS supervisor_profile_id  uuid NULL,
  ADD COLUMN IF NOT EXISTS coordinator_profile_id uuid NULL;

-- Backfill explícito para registros pré-existentes (default só vale em INSERT).
-- Nenhuma linha nova foi criada; apenas fixa o valor 'legacy' para o histórico.
UPDATE public.technicians
   SET registration_source = 'legacy'
 WHERE registration_source IS DISTINCT FROM 'legacy'
   AND created_at < now();

-- CHECKs (limites e valores válidos)
ALTER TABLE public.technicians
  ADD CONSTRAINT technicians_registration_source_check
    CHECK (registration_source IN ('legacy','import','manual','admin')),
  ADD CONSTRAINT technicians_login_len_check
    CHECK (login IS NULL OR char_length(login) <= 64),
  ADD CONSTRAINT technicians_segmento_len_check
    CHECK (segmento IS NULL OR char_length(segmento) <= 64),
  ADD CONSTRAINT technicians_notes_len_check
    CHECK (notes IS NULL OR char_length(notes) <= 1000);

-- FKs sem CASCADE — preserva integridade histórica; deleção do alvo é bloqueada.
ALTER TABLE public.technicians
  ADD CONSTRAINT technicians_operational_area_fk
    FOREIGN KEY (operational_area_id) REFERENCES public.operational_areas(id)
    ON DELETE RESTRICT ON UPDATE RESTRICT,
  ADD CONSTRAINT technicians_supervisor_profile_fk
    FOREIGN KEY (supervisor_profile_id) REFERENCES public.user_profiles(id)
    ON DELETE RESTRICT ON UPDATE RESTRICT,
  ADD CONSTRAINT technicians_coordinator_profile_fk
    FOREIGN KEY (coordinator_profile_id) REFERENCES public.user_profiles(id)
    ON DELETE RESTRICT ON UPDATE RESTRICT;

-- Índices
CREATE INDEX IF NOT EXISTS technicians_operational_area_idx
  ON public.technicians (operational_area_id);
CREATE INDEX IF NOT EXISTS technicians_supervisor_profile_idx
  ON public.technicians (supervisor_profile_id);
CREATE INDEX IF NOT EXISTS technicians_coordinator_profile_idx
  ON public.technicians (coordinator_profile_id);
CREATE INDEX IF NOT EXISTS technicians_inactive_idx
  ON public.technicians (id) WHERE active = false;
CREATE INDEX IF NOT EXISTS technicians_login_lower_idx
  ON public.technicians (lower(login)) WHERE login IS NOT NULL;

COMMENT ON COLUMN public.technicians.login                  IS 'Matrícula/login TOA. Livre; colisão vira pendência administrativa. Escrita apenas via RPC admin.';
COMMENT ON COLUMN public.technicians.segmento               IS 'Segmento administrativo. Escrita apenas via RPC admin.';
COMMENT ON COLUMN public.technicians.operational_area_id    IS 'Área operacional atribuída administrativamente. Validada como ativa no momento da gravação.';
COMMENT ON COLUMN public.technicians.active                 IS 'Ativo administrativo. Inativo não deleta a linha e preserva histórico.';
COMMENT ON COLUMN public.technicians.notes                  IS 'Observações administrativas. Não retornar para perfis somente de leitura.';
COMMENT ON COLUMN public.technicians.registration_source    IS 'legacy | import | manual | admin. Metadado; não entra em attendance_hash.';
COMMENT ON COLUMN public.technicians.supervisor_profile_id  IS 'Supervisor RESPONSÁVEL (0/1). Distinto do escopo de visualização em user_technician_assignments.';
COMMENT ON COLUMN public.technicians.coordinator_profile_id IS 'Coordenador RESPONSÁVEL (0/1). Opcional; ausência não é pendência universal.';
