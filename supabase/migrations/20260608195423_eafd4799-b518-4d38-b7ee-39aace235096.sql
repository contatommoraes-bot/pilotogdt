
-- =========================================================================
-- GDT v2 - Fase 1: Arquitetura do Banco de Dados
-- Sistema de auditoria de deslocamento operacional
-- Unidade operacional principal: VISITA OPERACIONAL (não OS)
-- =========================================================================

-- Função utilitária para atualizar updated_at
CREATE OR REPLACE FUNCTION public.gdt_set_updated_at()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  NEW.updated_at = now();
  RETURN NEW;
END;
$$;

-- =========================================================================
-- ENUM: status de geocodificação
-- =========================================================================
CREATE TYPE public.geocode_status_enum AS ENUM (
  'pending',
  'success',
  'failed',
  'manual'
);

-- =========================================================================
-- ENUM: regra de origem da consolidação da visita operacional
-- =========================================================================
CREATE TYPE public.visit_source_rule_enum AS ENUM (
  'wo_grouping',          -- 1 WO = 1 visita (regra principal)
  'composite_grouping'    -- agrupamento sem WO (técnico+data+contrato+endereço+início+fim)
);

-- =========================================================================
-- TABELA: technicians
-- Cadastra automaticamente os técnicos encontrados nas importações.
-- Um técnico possui apenas UM endereço atual (sem histórico).
-- =========================================================================
CREATE TABLE public.technicians (
  id UUID NOT NULL DEFAULT gen_random_uuid() PRIMARY KEY,
  technician_name TEXT NOT NULL,
  normalized_name TEXT NOT NULL,
  base_address TEXT,
  lat DOUBLE PRECISION,
  lng DOUBLE PRECISION,
  geocode_status public.geocode_status_enum NOT NULL DEFAULT 'pending',
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT technicians_normalized_name_unique UNIQUE (normalized_name)
);

CREATE INDEX idx_technicians_normalized_name ON public.technicians (normalized_name);

GRANT SELECT, INSERT, UPDATE, DELETE ON public.technicians TO authenticated;
GRANT ALL ON public.technicians TO service_role;

ALTER TABLE public.technicians ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Authenticated users can read technicians"
  ON public.technicians FOR SELECT TO authenticated USING (true);
CREATE POLICY "Authenticated users can insert technicians"
  ON public.technicians FOR INSERT TO authenticated WITH CHECK (true);
CREATE POLICY "Authenticated users can update technicians"
  ON public.technicians FOR UPDATE TO authenticated USING (true) WITH CHECK (true);
CREATE POLICY "Authenticated users can delete technicians"
  ON public.technicians FOR DELETE TO authenticated USING (true);

CREATE TRIGGER trg_technicians_updated_at
  BEFORE UPDATE ON public.technicians
  FOR EACH ROW EXECUTE FUNCTION public.gdt_set_updated_at();

-- =========================================================================
-- TABELA: addresses
-- Centraliza geocodificação de endereços.
-- Cada endereço normalizado é geocodificado apenas uma vez.
-- =========================================================================
CREATE TABLE public.addresses (
  id UUID NOT NULL DEFAULT gen_random_uuid() PRIMARY KEY,
  normalized_address TEXT NOT NULL,
  full_address TEXT NOT NULL,
  lat DOUBLE PRECISION,
  lng DOUBLE PRECISION,
  geocode_status public.geocode_status_enum NOT NULL DEFAULT 'pending',
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT addresses_normalized_address_unique UNIQUE (normalized_address)
);

CREATE INDEX idx_addresses_normalized_address ON public.addresses (normalized_address);
CREATE INDEX idx_addresses_geocode_status ON public.addresses (geocode_status);

GRANT SELECT, INSERT, UPDATE, DELETE ON public.addresses TO authenticated;
GRANT ALL ON public.addresses TO service_role;

ALTER TABLE public.addresses ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Authenticated users can read addresses"
  ON public.addresses FOR SELECT TO authenticated USING (true);
CREATE POLICY "Authenticated users can insert addresses"
  ON public.addresses FOR INSERT TO authenticated WITH CHECK (true);
CREATE POLICY "Authenticated users can update addresses"
  ON public.addresses FOR UPDATE TO authenticated USING (true) WITH CHECK (true);
CREATE POLICY "Authenticated users can delete addresses"
  ON public.addresses FOR DELETE TO authenticated USING (true);

CREATE TRIGGER trg_addresses_updated_at
  BEFORE UPDATE ON public.addresses
  FOR EACH ROW EXECUTE FUNCTION public.gdt_set_updated_at();

-- =========================================================================
-- TABELA: raw_attendances
-- Armazena dados brutos importados do Connect/TOA. 1 linha = 1 OS.
-- Filtros de importação (aplicados na camada de importação, não no banco):
--   COD não pode ser vazio, "-" ou "0 - CONTRATO DESATRIBUÍDO".
-- =========================================================================
CREATE TABLE public.raw_attendances (
  id UUID NOT NULL DEFAULT gen_random_uuid() PRIMARY KEY,
  technician_id UUID NOT NULL REFERENCES public.technicians(id) ON DELETE RESTRICT,
  technician_name_original TEXT NOT NULL,
  work_order TEXT,                     -- WO (pode ser null em raros casos)
  service_order TEXT NOT NULL,         -- OS
  contract_number TEXT,
  cod TEXT NOT NULL,
  start_time TIME,
  end_time TIME,
  registration_date DATE NOT NULL,
  destination_address TEXT NOT NULL,
  normalized_address TEXT NOT NULL,
  address_id UUID REFERENCES public.addresses(id) ON DELETE RESTRICT,
  imported_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX idx_raw_attendances_technician_id ON public.raw_attendances (technician_id);
CREATE INDEX idx_raw_attendances_address_id ON public.raw_attendances (address_id);
CREATE INDEX idx_raw_attendances_registration_date ON public.raw_attendances (registration_date);
CREATE INDEX idx_raw_attendances_work_order ON public.raw_attendances (work_order);
CREATE INDEX idx_raw_attendances_contract_number ON public.raw_attendances (contract_number);
CREATE INDEX idx_raw_attendances_tech_date ON public.raw_attendances (technician_id, registration_date);

GRANT SELECT, INSERT, UPDATE, DELETE ON public.raw_attendances TO authenticated;
GRANT ALL ON public.raw_attendances TO service_role;

ALTER TABLE public.raw_attendances ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Authenticated users can read raw_attendances"
  ON public.raw_attendances FOR SELECT TO authenticated USING (true);
CREATE POLICY "Authenticated users can insert raw_attendances"
  ON public.raw_attendances FOR INSERT TO authenticated WITH CHECK (true);
CREATE POLICY "Authenticated users can update raw_attendances"
  ON public.raw_attendances FOR UPDATE TO authenticated USING (true) WITH CHECK (true);
CREATE POLICY "Authenticated users can delete raw_attendances"
  ON public.raw_attendances FOR DELETE TO authenticated USING (true);

-- =========================================================================
-- TABELA: operational_visits
-- Visita operacional consolidada (unidade operacional principal).
-- Regras de transformação (aplicadas pela camada de importação/consolidação):
--   - Se existir WO: 1 WO = 1 visita; consolidar todas OS da mesma WO;
--     start_time = MIN(start_time), end_time = MAX(end_time).
--   - Se não existir WO: agrupar por técnico+data+contrato+endereço+início+fim.
--   - Mesmo endereço + contrato + horário => mesma visita.
--   - Mesmo endereço + contrato + horários diferentes => visitas diferentes.
--   - Registro com horário normal e outro com 00:00:00 => visitas diferentes.
-- Integridade: nenhuma visita sem técnico, sem data, ou com endereço inválido.
-- =========================================================================
CREATE TABLE public.operational_visits (
  id UUID NOT NULL DEFAULT gen_random_uuid() PRIMARY KEY,
  technician_id UUID NOT NULL REFERENCES public.technicians(id) ON DELETE RESTRICT,
  address_id UUID NOT NULL REFERENCES public.addresses(id) ON DELETE RESTRICT,
  visit_date DATE NOT NULL,
  work_order TEXT,
  contract_number TEXT,
  cod_summary TEXT,
  start_time TIME,
  end_time TIME,
  total_service_orders INTEGER NOT NULL DEFAULT 1,
  source_rule public.visit_source_rule_enum NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX idx_operational_visits_technician_id ON public.operational_visits (technician_id);
CREATE INDEX idx_operational_visits_address_id ON public.operational_visits (address_id);
CREATE INDEX idx_operational_visits_visit_date ON public.operational_visits (visit_date);
CREATE INDEX idx_operational_visits_work_order ON public.operational_visits (work_order);
CREATE INDEX idx_operational_visits_contract_number ON public.operational_visits (contract_number);
CREATE INDEX idx_operational_visits_tech_date ON public.operational_visits (technician_id, visit_date);

-- Unicidade quando há WO: 1 WO = 1 visita operacional
CREATE UNIQUE INDEX uq_operational_visits_work_order
  ON public.operational_visits (work_order)
  WHERE work_order IS NOT NULL;

-- Unicidade do agrupamento composto quando não há WO
CREATE UNIQUE INDEX uq_operational_visits_composite_no_wo
  ON public.operational_visits (
    technician_id,
    visit_date,
    contract_number,
    address_id,
    start_time,
    end_time
  )
  WHERE work_order IS NULL;

GRANT SELECT, INSERT, UPDATE, DELETE ON public.operational_visits TO authenticated;
GRANT ALL ON public.operational_visits TO service_role;

ALTER TABLE public.operational_visits ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Authenticated users can read operational_visits"
  ON public.operational_visits FOR SELECT TO authenticated USING (true);
CREATE POLICY "Authenticated users can insert operational_visits"
  ON public.operational_visits FOR INSERT TO authenticated WITH CHECK (true);
CREATE POLICY "Authenticated users can update operational_visits"
  ON public.operational_visits FOR UPDATE TO authenticated USING (true) WITH CHECK (true);
CREATE POLICY "Authenticated users can delete operational_visits"
  ON public.operational_visits FOR DELETE TO authenticated USING (true);

-- =========================================================================
-- TABELA: routes
-- Rota calculada para um técnico em um dia.
-- Guarda snapshot da residência usada na geração da rota.
-- Rotas históricas devem permanecer imutáveis após geradas (regra de negócio).
-- =========================================================================
CREATE TABLE public.routes (
  id UUID NOT NULL DEFAULT gen_random_uuid() PRIMARY KEY,
  technician_id UUID NOT NULL REFERENCES public.technicians(id) ON DELETE RESTRICT,
  route_date DATE NOT NULL,
  home_address_snapshot TEXT NOT NULL,
  home_lat_snapshot DOUBLE PRECISION,
  home_lng_snapshot DOUBLE PRECISION,
  total_km NUMERIC(10, 3),
  is_manual BOOLEAN NOT NULL DEFAULT false,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT routes_tech_date_unique UNIQUE (technician_id, route_date)
);

CREATE INDEX idx_routes_technician_id ON public.routes (technician_id);
CREATE INDEX idx_routes_route_date ON public.routes (route_date);
CREATE INDEX idx_routes_tech_date ON public.routes (technician_id, route_date);

GRANT SELECT, INSERT, UPDATE, DELETE ON public.routes TO authenticated;
GRANT ALL ON public.routes TO service_role;

ALTER TABLE public.routes ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Authenticated users can read routes"
  ON public.routes FOR SELECT TO authenticated USING (true);
CREATE POLICY "Authenticated users can insert routes"
  ON public.routes FOR INSERT TO authenticated WITH CHECK (true);
CREATE POLICY "Authenticated users can update routes"
  ON public.routes FOR UPDATE TO authenticated USING (true) WITH CHECK (true);
CREATE POLICY "Authenticated users can delete routes"
  ON public.routes FOR DELETE TO authenticated USING (true);

CREATE TRIGGER trg_routes_updated_at
  BEFORE UPDATE ON public.routes
  FOR EACH ROW EXECUTE FUNCTION public.gdt_set_updated_at();

-- =========================================================================
-- TABELA: route_waypoints
-- Sequência final da rota. É a "verdade operacional".
-- Alterações manuais do supervisor prevalecem sobre recálculos futuros.
-- =========================================================================
CREATE TABLE public.route_waypoints (
  id UUID NOT NULL DEFAULT gen_random_uuid() PRIMARY KEY,
  route_id UUID NOT NULL REFERENCES public.routes(id) ON DELETE CASCADE,
  operational_visit_id UUID NOT NULL REFERENCES public.operational_visits(id) ON DELETE RESTRICT,
  sequence_number INTEGER NOT NULL,
  is_excluded BOOLEAN NOT NULL DEFAULT false,
  exclusion_reason TEXT,
  manually_reordered BOOLEAN NOT NULL DEFAULT false,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT route_waypoints_route_visit_unique UNIQUE (route_id, operational_visit_id),
  CONSTRAINT route_waypoints_route_sequence_unique UNIQUE (route_id, sequence_number)
);

CREATE INDEX idx_route_waypoints_route_id ON public.route_waypoints (route_id);
CREATE INDEX idx_route_waypoints_operational_visit_id ON public.route_waypoints (operational_visit_id);

GRANT SELECT, INSERT, UPDATE, DELETE ON public.route_waypoints TO authenticated;
GRANT ALL ON public.route_waypoints TO service_role;

ALTER TABLE public.route_waypoints ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Authenticated users can read route_waypoints"
  ON public.route_waypoints FOR SELECT TO authenticated USING (true);
CREATE POLICY "Authenticated users can insert route_waypoints"
  ON public.route_waypoints FOR INSERT TO authenticated WITH CHECK (true);
CREATE POLICY "Authenticated users can update route_waypoints"
  ON public.route_waypoints FOR UPDATE TO authenticated USING (true) WITH CHECK (true);
CREATE POLICY "Authenticated users can delete route_waypoints"
  ON public.route_waypoints FOR DELETE TO authenticated USING (true);

-- =========================================================================
-- COMENTÁRIOS / DOCUMENTAÇÃO DAS REGRAS DE TRANSFORMAÇÃO
-- =========================================================================
COMMENT ON TABLE public.technicians IS
  'Técnicos. Criados automaticamente nas importações via normalized_name (único). Apenas endereço atual; sem histórico.';

COMMENT ON TABLE public.addresses IS
  'Endereços normalizados. Geocodificados apenas uma vez; reutilizados por normalized_address (único).';

COMMENT ON TABLE public.raw_attendances IS
  'Dados brutos importados (1 linha = 1 OS). Filtro de importação: ignorar registros cujo COD seja vazio, "-" ou "0 - CONTRATO DESATRIBUÍDO". Dados nunca devem ser alterados após importados.';

COMMENT ON TABLE public.operational_visits IS
  'Visita operacional consolidada (unidade operacional principal do GDT). Regras: (1) se houver WO, 1 WO = 1 visita, consolidando todas as OS, com start_time=MIN e end_time=MAX; (2) sem WO, agrupar por técnico+data+contrato+endereço+início+fim; (3) mesmo endereço+contrato+horário = mesma visita; (4) horários diferentes = visitas diferentes; (5) horário normal vs 00:00:00 = visitas diferentes. Toda visita deve ter técnico, data e endereço válido.';

COMMENT ON TABLE public.routes IS
  'Rota calculada para um técnico em um dia. Snapshot da residência preservado para imutabilidade histórica. Mudanças futuras no endereço do técnico não alteram rotas históricas.';

COMMENT ON TABLE public.route_waypoints IS
  'Sequência final da rota — verdade operacional. Alterações manuais do supervisor (manually_reordered/is_excluded) prevalecem sobre qualquer recálculo automático futuro.';

COMMENT ON COLUMN public.operational_visits.source_rule IS
  'Regra de origem da consolidação: wo_grouping (por WO) ou composite_grouping (sem WO).';

COMMENT ON COLUMN public.route_waypoints.manually_reordered IS
  'Quando true, o waypoint foi reordenado manualmente pelo supervisor e não deve ser sobrescrito por recálculo automático.';
