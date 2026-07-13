
-- =========================================================================
-- 1) TABELA operational_areas
-- =========================================================================
CREATE TABLE public.operational_areas (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name text NOT NULL,
  city text NOT NULL,
  state text NOT NULL DEFAULT 'PA',
  lat_min double precision NOT NULL,
  lat_max double precision NOT NULL,
  lng_min double precision NOT NULL,
  lng_max double precision NOT NULL,
  active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT operational_areas_lat_range_chk CHECK (lat_min < lat_max),
  CONSTRAINT operational_areas_lng_range_chk CHECK (lng_min < lng_max)
);

-- Unique index parcial: uma única área ATIVA por cidade/UF (case-insensitive)
CREATE UNIQUE INDEX operational_areas_city_state_active_uidx
  ON public.operational_areas (upper(city), upper(state))
  WHERE active = true;

CREATE INDEX operational_areas_city_state_idx
  ON public.operational_areas (upper(city), upper(state));

-- GRANTs
GRANT SELECT ON public.operational_areas TO authenticated;
GRANT ALL ON public.operational_areas TO service_role;

-- RLS
ALTER TABLE public.operational_areas ENABLE ROW LEVEL SECURITY;

CREATE POLICY "operational_areas_select_active_profiles"
  ON public.operational_areas
  FOR SELECT
  TO authenticated
  USING (public.is_active_profile(auth.uid()));

CREATE POLICY "operational_areas_manage_management"
  ON public.operational_areas
  FOR ALL
  TO authenticated
  USING (public.is_management(auth.uid()))
  WITH CHECK (public.is_management(auth.uid()));

-- Trigger de updated_at (reaproveita função existente gdt_set_updated_at)
CREATE TRIGGER trg_operational_areas_set_updated_at
  BEFORE UPDATE ON public.operational_areas
  FOR EACH ROW EXECUTE FUNCTION public.gdt_set_updated_at();

-- =========================================================================
-- 2) SEED inicial (idempotente)
-- =========================================================================
INSERT INTO public.operational_areas (name, city, state, lat_min, lat_max, lng_min, lng_max, active)
VALUES
  ('Grande Belém - Belém',      'BELEM',       'PA', -1.70, -1.00, -48.80, -48.20, true),
  ('Grande Belém - Ananindeua', 'ANANINDEUA',  'PA', -1.70, -1.00, -48.80, -48.20, true),
  ('Grande Belém - Marituba',   'MARITUBA',    'PA', -1.70, -1.00, -48.80, -48.20, true),
  ('Paragominas',               'PARAGOMINAS', 'PA', -3.15, -2.85, -47.60, -47.20, true),
  ('Castanhal',                 'CASTANHAL',   'PA', -1.35, -1.15, -47.95, -47.85, true)
ON CONFLICT DO NOTHING;

-- =========================================================================
-- 3) Helper functions (SECURITY DEFINER, search_path = public)
-- =========================================================================

-- Retorna a área operacional ativa para (city, state), case-insensitive.
CREATE OR REPLACE FUNCTION public.fn_find_operational_area(
  p_city text,
  p_state text
) RETURNS public.operational_areas
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT *
  FROM public.operational_areas
  WHERE active = true
    AND upper(city) = upper(coalesce(p_city, ''))
    AND upper(state) = upper(coalesce(p_state, ''))
  LIMIT 1;
$$;

-- Retorna true se existe área ativa para (city, state) E (lat, lng) cai dentro dela.
-- Retorna false se não houver área OU se a coord estiver fora.
CREATE OR REPLACE FUNCTION public.fn_is_coord_in_operational_area(
  p_city text,
  p_state text,
  p_lat double precision,
  p_lng double precision
) RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.operational_areas oa
    WHERE oa.active = true
      AND upper(oa.city) = upper(coalesce(p_city, ''))
      AND upper(oa.state) = upper(coalesce(p_state, ''))
      AND p_lat IS NOT NULL AND p_lng IS NOT NULL
      AND p_lat BETWEEN oa.lat_min AND oa.lat_max
      AND p_lng BETWEEN oa.lng_min AND oa.lng_max
  );
$$;

GRANT EXECUTE ON FUNCTION public.fn_find_operational_area(text, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.fn_is_coord_in_operational_area(text, text, double precision, double precision) TO authenticated, service_role;

-- =========================================================================
-- 4) Substituir fn_enforce_visit_snapshot_immutability
-- =========================================================================
-- Comportamento preservado:
--   * snapshot NULL -> NULL: permite (limpeza para reprocessamento)
--   * snapshot NULL -> valor: permite (primeira consolidação)
--   * snapshot preenchido -> alteração: BLOQUEIA, exceto quando a coord antiga
--     estiver claramente inválida para a área operacional da cidade do endereço
--     (mesma "válvula de segurança" que existia hoje, agora parametrizada).
--
-- Rollback: recriar a versão anterior desta função (texto original preservado
-- em src/integrations/supabase/... funções do db-functions listado na base).
CREATE OR REPLACE FUNCTION public.fn_enforce_visit_snapshot_immutability()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $function$
DECLARE
    v_addr_city  text;
    v_addr_state text;
    v_old_ok     boolean;
BEGIN
    -- Permitir limpar (setar para NULL) para reprocessamento controlado.
    IF NEW.snapshot_latitude IS NULL AND OLD.snapshot_latitude IS NOT NULL THEN
        RETURN NEW;
    END IF;

    -- Se o snapshot já estava preenchido e algum campo consolidado mudou:
    IF OLD.snapshot_latitude IS NOT NULL AND (
        NEW.snapshot_latitude IS DISTINCT FROM OLD.snapshot_latitude OR
        NEW.snapshot_longitude IS DISTINCT FROM OLD.snapshot_longitude OR
        NEW.snapshot_address IS DISTINCT FROM OLD.snapshot_address OR
        NEW.geo_source IS DISTINCT FROM OLD.geo_source
    ) THEN
        -- Obter cidade/UF a partir do endereço mestre da visita.
        SELECT a.city, a.state
          INTO v_addr_city, v_addr_state
          FROM public.addresses a
         WHERE a.id = COALESCE(NEW.address_id, OLD.address_id);

        -- Se a coord ANTIGA já cai dentro de uma área operacional válida para
        -- a cidade/UF da visita, é imutável.
        v_old_ok := public.fn_is_coord_in_operational_area(
                      v_addr_city, v_addr_state,
                      OLD.snapshot_latitude, OLD.snapshot_longitude);

        IF v_old_ok THEN
            RAISE EXCEPTION 'Imutabilidade violada: Snapshots geográficos e de endereço não podem ser alterados após consolidados.';
        END IF;
        -- Coord antiga fora da área -> permite corrigir.
        RETURN NEW;
    END IF;

    RETURN NEW;
END;
$function$;

-- =========================================================================
-- 5) Substituir backfill_address_coords_to_visits
-- =========================================================================
CREATE OR REPLACE FUNCTION public.backfill_address_coords_to_visits(
  p_address_id uuid,
  p_lat double precision,
  p_lng double precision
) RETURNS void
LANGUAGE plpgsql
SET search_path = public
AS $function$
DECLARE
    v_city  text;
    v_state text;
BEGIN
    SELECT city, state INTO v_city, v_state
      FROM public.addresses WHERE id = p_address_id;

    UPDATE public.operational_visits
    SET
        snapshot_latitude = p_lat,
        snapshot_longitude = p_lng,
        geo_source = 'manual_backfill_correction'
    WHERE
        address_id = p_address_id
        AND (
            snapshot_latitude IS NULL
            OR snapshot_longitude IS NULL
            -- Permitir sobrescrever se a coord atual estiver fora da área
            -- operacional da cidade/UF do endereço.
            OR NOT public.fn_is_coord_in_operational_area(
                     v_city, v_state, snapshot_latitude, snapshot_longitude)
        );
END;
$function$;
