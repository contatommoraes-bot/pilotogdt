-- 1. Criar o tipo enum para waypoint_type se não existir
DO $$ BEGIN
    CREATE TYPE public.waypoint_type AS ENUM ('BASE_START', 'VISIT', 'BASE_END', 'MANUAL_STOP');
EXCEPTION
    WHEN duplicate_object THEN null;
END $$;

-- 2. Adicionar a coluna waypoint_type à tabela route_waypoints
ALTER TABLE public.route_waypoints 
ADD COLUMN IF NOT EXISTS waypoint_type public.waypoint_type DEFAULT 'VISIT';

-- 3. Alterar operational_visit_id para permitir NULL
ALTER TABLE public.route_waypoints 
ALTER COLUMN operational_visit_id DROP NOT NULL;

-- 4. Criar ou atualizar a constraint de unicidade (route_id + operational_visit_id)
-- Primeiro removemos as antigas que possam estar bloqueando
ALTER TABLE public.route_waypoints DROP CONSTRAINT IF EXISTS route_waypoints_route_visit_unique;
ALTER TABLE public.route_waypoints DROP CONSTRAINT IF EXISTS route_waypoints_route_id_operational_visit_id_key;

-- Criamos um índice único parcial (que permite múltiplos NULLs no operational_visit_id)
CREATE UNIQUE INDEX route_waypoints_route_visit_unique 
ON public.route_waypoints (route_id, operational_visit_id) 
WHERE operational_visit_id IS NOT NULL;

-- 5. Adicionar regra de integridade via Check Constraint
ALTER TABLE public.route_waypoints DROP CONSTRAINT IF EXISTS check_visit_has_id;
ALTER TABLE public.route_waypoints 
ADD CONSTRAINT check_visit_has_id 
CHECK (
    (waypoint_type = 'VISIT' AND operational_visit_id IS NOT NULL) OR 
    (waypoint_type != 'VISIT')
);

-- 6. Garantir permissões
GRANT SELECT, INSERT, UPDATE, DELETE ON public.route_waypoints TO authenticated;
GRANT ALL ON public.route_waypoints TO service_role;
