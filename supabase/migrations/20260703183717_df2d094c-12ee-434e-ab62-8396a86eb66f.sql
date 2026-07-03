ALTER TABLE public.operational_visits DROP CONSTRAINT IF EXISTS operational_visits_stop_reason_check;
ALTER TABLE public.operational_visits ADD CONSTRAINT operational_visits_stop_reason_check CHECK (
  stop_reason IS NULL OR stop_reason = ANY (ARRAY[
    'APOIO_A_OUTRO_TECNICO',
    'RETORNO_A_BASE',
    'BUSCA_DE_MATERIAL',
    'ALMOCO',
    'REUNIAO',
    'APOIO_OPERACIONAL',
    'ATIVIDADE_DESATRIBUIDA',
    'ATIVIDADE_FORA_TOA',
    'CORRECAO_DE_GEO',
    'OUTROS'
  ])
);