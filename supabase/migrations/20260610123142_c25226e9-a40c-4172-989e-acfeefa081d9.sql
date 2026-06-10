-- Remover índices antigos que usavam visit_date ou address_id
DROP INDEX IF EXISTS uq_operational_visits_composite_no_wo;

-- Criar novo índice de unicidade para o agrupamento composto sem WO (Regras 2-6)
-- Usamos COALESCE para tratar NULLs nos horários e contrato como strings vazias/padrão,
-- garantindo que o índice de unicidade funcione como esperado para registros "sem horário".
CREATE UNIQUE INDEX uq_operational_visits_composite_v2
  ON public.operational_visits (
    technician_id,
    registration_date,
    coalesce(contract_number, ''),
    normalized_address,
    coalesce(start_time, '00:00:00'),
    coalesce(end_time, '00:00:00')
  )
  WHERE work_order IS NULL;

COMMENT ON INDEX uq_operational_visits_composite_v2 IS 'Garante a Regra 2-6: uma visita única para o mesmo técnico, data, contrato, endereço e horários (quando não há WO).';
