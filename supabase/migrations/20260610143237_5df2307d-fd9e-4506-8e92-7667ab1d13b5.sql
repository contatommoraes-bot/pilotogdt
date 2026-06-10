-- 1. Criar o tipo enumerado para status de rota se não existir
DO $$ 
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'route_status_enum') THEN
        CREATE TYPE public.route_status_enum AS ENUM ('DRAFT', 'READY_FOR_CALCULATION', 'CALCULATED', 'LOCKED');
    END IF;
END $$;

-- 2. Adicionar colunas à tabela routes
ALTER TABLE public.routes 
ADD COLUMN IF NOT EXISTS status public.route_status_enum NOT NULL DEFAULT 'DRAFT',
ADD COLUMN IF NOT EXISTS calculated_distance_meters NUMERIC(10,3),
ADD COLUMN IF NOT EXISTS calculated_duration_seconds INTEGER,
ADD COLUMN IF NOT EXISTS approved_distance_meters NUMERIC(10,3),
ADD COLUMN IF NOT EXISTS approved_duration_seconds INTEGER,
ADD COLUMN IF NOT EXISTS adjustment_reason TEXT,
ADD COLUMN IF NOT EXISTS adjustment_notes TEXT,
ADD COLUMN IF NOT EXISTS approved_by_id UUID,
ADD COLUMN IF NOT EXISTS approved_by_name TEXT,
ADD COLUMN IF NOT EXISTS approved_at TIMESTAMP WITH TIME ZONE,
ADD COLUMN IF NOT EXISTS locked_by_id UUID,
ADD COLUMN IF NOT EXISTS locked_by_name TEXT,
ADD COLUMN IF NOT EXISTS locked_at TIMESTAMP WITH TIME ZONE,
ADD COLUMN IF NOT EXISTS reopened_at TIMESTAMP WITH TIME ZONE,
ADD COLUMN IF NOT EXISTS reopened_by_id UUID,
ADD COLUMN IF NOT EXISTS reopened_by_name TEXT,
ADD COLUMN IF NOT EXISTS reopen_reason TEXT;

-- 3. Adicionar CHECKs de auditoria na tabela routes
-- Garante que approved_by_id, approved_by_name e approved_at sejam preenchidos ou limpos juntos
ALTER TABLE public.routes 
ADD CONSTRAINT routes_approval_audit_check 
CHECK (
    (approved_by_id IS NULL AND approved_by_name IS NULL AND approved_at IS NULL) OR 
    (approved_by_id IS NOT NULL AND approved_by_name IS NOT NULL AND approved_at IS NOT NULL)
);

-- Garante que locked_by_id, locked_by_name e locked_at sejam preenchidos ou limpos juntos
ALTER TABLE public.routes 
ADD CONSTRAINT routes_lock_audit_check 
CHECK (
    (locked_by_id IS NULL AND locked_by_name IS NULL AND locked_at IS NULL) OR 
    (locked_by_id IS NOT NULL AND locked_by_name IS NOT NULL AND locked_at IS NOT NULL)
);

-- 4. Adicionar colunas à tabela route_waypoints
ALTER TABLE public.route_waypoints
ADD COLUMN IF NOT EXISTS calculated_distance_meters NUMERIC(10,3),
ADD COLUMN IF NOT EXISTS calculated_duration_seconds INTEGER,
ADD COLUMN IF NOT EXISTS adjustment_reason TEXT,
ADD COLUMN IF NOT EXISTS adjustment_notes TEXT;

-- 5. Função de trigger específica para routes
CREATE OR REPLACE FUNCTION public.fn_enforce_route_lock()
RETURNS TRIGGER AS $$
BEGIN
    -- Se a rota já está bloqueada e tentarem alterar algo que não seja o status ou as colunas de reabertura
    IF OLD.status = 'LOCKED' AND NEW.status = 'LOCKED' THEN
        RAISE EXCEPTION 'A rota está bloqueada (LOCKED) e não pode ser alterada. Reabra a rota para fazer ajustes.';
    END IF;

    -- Se estiver reabrindo a rota (LOCKED -> qualquer outro), garantir que os dados de reabertura estão presentes
    IF OLD.status = 'LOCKED' AND NEW.status != 'LOCKED' THEN
        IF NEW.reopen_reason IS NULL OR NEW.reopened_by_id IS NULL THEN
            RAISE EXCEPTION 'Para reabrir uma rota, é obrigatório informar o motivo e o responsável (reopen_reason, reopened_by_id).';
        END IF;
    END IF;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- 6. Função de trigger específica para route_waypoints
CREATE OR REPLACE FUNCTION public.fn_check_route_lock_on_waypoints()
RETURNS TRIGGER AS $$
DECLARE
    v_route_status public.route_status_enum;
BEGIN
    -- Obter o status da rota associada
    SELECT status INTO v_route_status FROM public.routes WHERE id = COALESCE(NEW.route_id, OLD.route_id);

    IF v_route_status = 'LOCKED' THEN
        RAISE EXCEPTION 'Não é possível alterar paradas (waypoints) de uma rota que está bloqueada (LOCKED).';
    END IF;

    IF TG_OP = 'DELETE' THEN
        RETURN OLD;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- 7. Aplicar as triggers
DROP TRIGGER IF EXISTS trg_enforce_route_lock ON public.routes;
CREATE TRIGGER trg_enforce_route_lock
BEFORE UPDATE ON public.routes
FOR EACH ROW EXECUTE FUNCTION public.fn_enforce_route_lock();

DROP TRIGGER IF EXISTS trg_check_route_lock_on_waypoints ON public.route_waypoints;
CREATE TRIGGER trg_check_route_lock_on_waypoints
BEFORE INSERT OR UPDATE OR DELETE ON public.route_waypoints
FOR EACH ROW EXECUTE FUNCTION public.fn_check_route_lock_on_waypoints();

-- 8. Garantir permissões básicas para as novas colunas
GRANT SELECT, INSERT, UPDATE, DELETE ON public.routes TO authenticated;
GRANT ALL ON public.routes TO service_role;

GRANT SELECT, INSERT, UPDATE, DELETE ON public.route_waypoints TO authenticated;
GRANT ALL ON public.route_waypoints TO service_role;
