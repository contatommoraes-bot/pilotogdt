-- 1) user_extra_permissions: grants explícitos por usuário
CREATE TABLE IF NOT EXISTS public.user_extra_permissions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_profile_id uuid NOT NULL REFERENCES public.user_profiles(id) ON DELETE CASCADE,
  permission text NOT NULL,
  granted_by uuid REFERENCES auth.users(id),
  granted_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (user_profile_id, permission)
);
GRANT SELECT ON public.user_extra_permissions TO authenticated;
GRANT ALL ON public.user_extra_permissions TO service_role;
ALTER TABLE public.user_extra_permissions ENABLE ROW LEVEL SECURITY;
CREATE POLICY uep_select_self_or_admin ON public.user_extra_permissions
  FOR SELECT TO authenticated
  USING (
    public.is_admin(auth.uid())
    OR EXISTS (SELECT 1 FROM public.user_profiles p WHERE p.id = user_profile_id AND p.auth_user_id = auth.uid())
  );

CREATE OR REPLACE FUNCTION public.user_has_extra_permission(_uid uuid, _permission text)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.user_extra_permissions uep
    JOIN public.user_profiles p ON p.id = uep.user_profile_id
    WHERE p.auth_user_id = _uid AND p.status = 'active' AND uep.permission = _permission
  );
$$;

-- 2) can_perform_action: adiciona manage_downtime_codes com regra específica
CREATE OR REPLACE FUNCTION public.can_perform_action(_action text, _uid uuid DEFAULT auth.uid())
 RETURNS boolean LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE v_role text; v_status text;
BEGIN
  SELECT role::text, status INTO v_role, v_status FROM public.user_profiles WHERE auth_user_id = _uid LIMIT 1;
  IF v_role IS NULL OR v_status <> 'active' THEN RETURN false; END IF;
  IF v_role = 'admin' THEN RETURN true; END IF;
  IF v_role = 'consulta' THEN RETURN false; END IF;

  IF _action = 'manage_downtime_codes' THEN
    IF v_role = 'gerencia' THEN RETURN true; END IF;
    RETURN public.user_has_extra_permission(_uid, 'manage_downtime_codes');
  END IF;

  IF v_role = 'gerencia' THEN
    RETURN _action IN ('import','consolidate','manage_base','fix_geo','retry_geocode','calculate_route','add_manual_stop','exclude_waypoint','edit_sequence','approve_route','reopen_route','manage_teams','manage_operational_areas');
  END IF;
  IF v_role = 'coordenacao' THEN
    RETURN _action IN ('import','consolidate','manage_base','fix_geo','retry_geocode','calculate_route','add_manual_stop','exclude_waypoint','edit_sequence','approve_route','reopen_route','manage_teams','manage_operational_areas');
  END IF;
  IF v_role IN ('supervisao','supervisor') THEN
    RETURN _action IN ('manage_base','fix_geo','retry_geocode','calculate_route','add_manual_stop','exclude_waypoint','edit_sequence','approve_route');
  END IF;
  RETURN false;
END;
$$;

-- 3) downtime_codes
CREATE TABLE public.downtime_codes (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  code text NOT NULL UNIQUE,
  description text NOT NULL,
  classification text NOT NULL DEFAULT 'unclassified' CHECK (classification IN ('productive','unproductive','unclassified')),
  requires_cop_validation boolean NOT NULL DEFAULT false,
  is_expurgo boolean NOT NULL DEFAULT false,
  active boolean NOT NULL DEFAULT true,
  notes text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
GRANT SELECT ON public.downtime_codes TO authenticated;
GRANT ALL ON public.downtime_codes TO service_role;
ALTER TABLE public.downtime_codes ENABLE ROW LEVEL SECURITY;
CREATE POLICY downtime_codes_select_authenticated ON public.downtime_codes
  FOR SELECT TO authenticated USING (public.is_active_profile(auth.uid()));

CREATE TRIGGER trg_downtime_codes_updated_at BEFORE UPDATE ON public.downtime_codes
  FOR EACH ROW EXECUTE FUNCTION public.gdt_set_updated_at();

-- 4) auditoria: coluna target_downtime_code_id
ALTER TABLE public.user_audit_log ADD COLUMN IF NOT EXISTS target_downtime_code_id uuid REFERENCES public.downtime_codes(id) ON DELETE SET NULL;
CREATE INDEX IF NOT EXISTS idx_user_audit_log_downtime_code ON public.user_audit_log(target_downtime_code_id) WHERE target_downtime_code_id IS NOT NULL;

-- 5) Seed dos códigos observados
INSERT INTO public.downtime_codes (code, description) VALUES
('526','T.T - ERRO DE LEITURA SMART'),('521','T.T - INTERMITENTE'),('570','NECESSÁRIO REFAZER CABEAMENTO COAXIAL'),('111','REAGENDAMENTO SOLICITADO PELO CLIENTE'),('545','CONECTOR TAP - FORA DO PADRÃO - TROCA'),('404','CLIENTE RECUSA-SE A DEVOLVER O EQUIPAMENTO'),('211','NAP LOTADA'),('112','SEM ACESSO AO DG / SÓTÃO'),('204','BACKBONE COM PROBLEMA'),('430','EQUIPAMENTO RETIRADO'),('125','CLIENTE DESISTE DA AGENDA'),('546','CONECTOR MDU LNB OXIDADO - TROCA'),('561','PONTO SEM CADASTRO NÃO REGULARIZADO'),('525','T.T - FALHA EM IMAGEM/QUADRICULANDO'),('589','CONECTOR ÓPTICO REDE EXTERNA NAP DANIFICADO - TROCA'),('566','DROP REFEITO'),('484','TROCA DE EXTENDOR MESH QUEIMADO'),('205','TAP LOTADO / SEM TAP / TAP ESGOTADO'),('202','NODE EM OUTAGE'),('520','T.T - NÃO ATUALIZA SW'),('527','T.T - NÃO NAVEGA'),('534','RESET NA CONFIG TERMINAL - SOLICIT SENHA'),('556','SEM DEFEITO NO PRODUTO RECLAMADO'),('543','CONECTOR TAP OXIDADO - TROCA'),('555','SEM DEFEITO NO PRODUTO VIRTUA RECLAMADO'),('565','ENTREGA DE CABOS ESPECIAIS'),('471','RECONFIGURACAO DO SSID - SENHA EXTENSOR'),('316','RUA NAO CABEADA GPON'),('104','FALTA DE MATERIAL'),('529','T.T – MODELO NÃO COMPATÍVEL'),('101','ENDEREÇO NÃO LOCALIZADO'),('562','CABO RECONECTADO IDENTIFICADO MDU-LNB'),('126','SITUAÇÃO PONTUAL DE RISCO'),('206','PRÉDIO SEM BACKBONE'),('402',E'DIVERGENTE \\ ENDEREÇO DIVERGENTE'),('409','SERVIÇO CONCLUÍDO'),('301','TIPO DE OS INCORRETA'),('544','CONECTOR TAP MAL FEITO - TROCA'),('200','DATACENTER/HEADEND COM PROBLEMAS'),('522','T.T - IN / OUT QUEIMADAS'),('106','CLIENTE AUSENTE'),('209','PREDIO SEM BACKBONE GPON'),('557','SEM DEFEITO NO PRODUTO NETFONE RECLAMADO'),('110','PROBLEMA NA TUBULAÇÃO'),('536','RECONFIGURADO ROTEADOR DO CLIENTE'),('445','CONEXOES DE REDE DE DADOS REFEITAS'),('549','VELOCIDADE CONFORME CONTRATADA'),('574','CORREÇÃO EFETUADA NO DATA CENTER'),('571','ENCAMINHADO PARA RESOLUÇÃO NO N3'),('553','INSTRUÇÕES DE USO DO CONTROLE REMOTO'),('328','ENTREGA CONCLUÍDA'),('217','BACKBONE GPON COM PROBLEMA'),('594','RECONFIGURAÇÃO DA SENHA DE WI - FI'),('425','TROCA DE TECNOLOGIA'),('308','INSTALAÇÃO NÃO CONTEMPLARA PADRÃO'),('540','CONECTOR INTERNO OXIDADO - TROCA'),('477','INSTALACAO MESH CABEADA'),('103','CHUVA'),('447','NECESSARIO REFAZER CABEAMENTO'),('535','RESET NA CONFIG TERMINAL - NÃO ATUALIZA'),('408','SERVIÇO CONCLUÍDO SEM MOVIMENTAÇÃO DE MATERIAIS'),('541','CONECTOR INTERNO MAL FEITO - TROCA'),('410','INSTALACAO EFETUADA VIRTUA'),('302','CANCELAMENTO PELO CLIENTE'),('128','128 - TUB. GPON OBSTRUIDA SOLUCAO COM CABO HFC'),('588','CONECTOR ÓPTICO MDU/DIO DANIFICADO - TROCA'),('476','RECONFIGURADO - PAREAMENTO EXTENSORES'),('564','CABOS ESPECIAIS COM DEFEITO - TROCA'),('551','SINTONIA EFETUADA - AV / HDMI'),('507','PASSIVO MDU QUEIM./DEGRAD. - TROCA'),('542','CONECTOR INTERNO FORA DO PADRÃO - TROCA'),('533','RESET NA CONFIG TERMINAL - TRAVADO'),('586','REFEITO CABEAMENTO OPTICO'),('506','PASSIVO INTERNO FORA DO PADRÃO - TROCA'),('537','RECONFIGURADO ROTEADOR CLARO-WIFI'),('584','CONECTOR ÓPTICO INTERNO DANIFICADO - TROCA'),('563','RECONEXÃO DOS CABOS NO EQUIPAMENTO DO CLIENTE'),('203','REDE EXTERNA COM PROBLEMA'),('530','T.T - POR OUTRO COLOCADO NO MESMO SERVIÇO'),('583','NECESSÁRIO REFAZER CABEAMENTO ÓPTICO'),('500','READEQUAÇÃO DE SINAL'),('523','T.T - ALCANCE WIFI'),('440','EQUIPAMENTO ROUBADO / FURTADO / EXTRAVIADO'),('510','FONTE COM DEFEITO - TROCA'),('706','ENVIO DE CHIP VIA CORREIO'),('518','T.T - NÃO HABILITA / NÃO SINCRONIZA'),('524','T.T - SOLIC. CLIENTE'),('516','T.T - TRAVADO'),('306','NÃO RESIDE NO ENDEREÇO'),('505','PASSIVO INTERNO QUEIMADO / DEGRADADO - TROCA'),('579','LIMPEZA DE RUÍDO EXECUTADA'),('474','REPOSICIONADO O EXTENSOR'),('567','CABEAMENTO COAXIAL REFEITO'),('107','ENTRADA NÃO AUTORIZADA'),('305','TRECHO DE RUA NÃO CABEADA / RUA NÃO CABEADA'),('558','BOOT NO TERMINAL'),('591','PATCH CORD COM DEFEITO TROCA'),('105','SEM ENERGIA ELÉTRICA NA REGIÃO / PRÉDIO / RESIDÊNCIA'),('514','ENVIO DE HIT - HABILITAR CANAIS'),('552','INSTRUÇÕES DO USO DA INTERATIVIDADE'),('501','AMPLIFICADOR EQUALIZADO'),('560','EQUIPAMENTO / REDE DE DADOS COM DEFEITO'),('573','CENTRO DE TRANSMISSÃO COM PROBLEMA (HEADEND)'),('509','CABLE ISOLATOR DANIFICADO / QUEIMADO - TROCA'),('312','CLIENTE NÃO SOLICITOU SERVIÇO'),('517','T.T - QUEIMADO'),('100','AGENDAMENTO NÃO CUMPRIDO')
ON CONFLICT (code) DO NOTHING;

INSERT INTO public.downtime_codes (code, description, is_expurgo)
VALUES ('0','CONTRATO DESATRIBUÍDO / SEM CÓDIGO', true)
ON CONFLICT (code) DO UPDATE SET is_expurgo = true;

INSERT INTO public.downtime_codes (code, description)
VALUES ('131','SEM CLASSIFICAÇÃO / PENDENTE')
ON CONFLICT (code) DO NOTHING;

UPDATE public.downtime_codes SET requires_cop_validation = true WHERE code IN ('101','106','107','125','306');

-- 6) RPCs SECURITY DEFINER
CREATE OR REPLACE FUNCTION public.rpc_downtime_code_create(
  _code text, _description text, _classification text,
  _requires_cop boolean, _is_expurgo boolean, _notes text, _reason text
) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_uid uuid := auth.uid(); v_actor_profile uuid; v_id uuid; v_code text;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'Usuário não autenticado.'; END IF;
  IF NOT public.can_perform_action('manage_downtime_codes', v_uid) THEN
    RAISE EXCEPTION 'Sem permissão para gerenciar códigos de baixa.';
  END IF;
  IF _reason IS NULL OR btrim(_reason) = '' THEN RAISE EXCEPTION 'Motivo é obrigatório.'; END IF;
  IF _code IS NULL OR btrim(_code) = '' THEN RAISE EXCEPTION 'Código é obrigatório.'; END IF;
  v_code := btrim(_code);
  IF v_code !~ '^[0-9]+$' THEN RAISE EXCEPTION 'Código deve ser numérico.'; END IF;
  IF _description IS NULL OR btrim(_description) = '' THEN RAISE EXCEPTION 'Descrição é obrigatória.'; END IF;
  IF COALESCE(_classification,'unclassified') NOT IN ('productive','unproductive','unclassified') THEN
    RAISE EXCEPTION 'Classificação inválida.';
  END IF;
  INSERT INTO public.downtime_codes (code, description, classification, requires_cop_validation, is_expurgo, notes, active)
  VALUES (v_code, btrim(_description), COALESCE(_classification,'unclassified'), COALESCE(_requires_cop,false), COALESCE(_is_expurgo,false), NULLIF(btrim(_notes),''), true)
  RETURNING id INTO v_id;
  SELECT id INTO v_actor_profile FROM public.user_profiles WHERE auth_user_id = v_uid;
  INSERT INTO public.user_audit_log (actor_user_id, actor_profile_id, action, target_downtime_code_id, details)
  VALUES (v_uid, v_actor_profile, 'downtime_code_created', v_id,
    jsonb_build_object('reason', _reason, 'after', jsonb_build_object(
      'code', v_code, 'description', btrim(_description),
      'classification', COALESCE(_classification,'unclassified'),
      'requires_cop_validation', COALESCE(_requires_cop,false),
      'is_expurgo', COALESCE(_is_expurgo,false), 'notes', NULLIF(btrim(_notes),''), 'active', true)));
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.rpc_downtime_code_update(
  _id uuid, _description text, _classification text,
  _requires_cop boolean, _is_expurgo boolean, _notes text, _reason text
) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_uid uuid := auth.uid(); v_actor_profile uuid;
  v_before public.downtime_codes; v_after public.downtime_codes;
  v_changed text[] := ARRAY[]::text[]; v_sensitive boolean := false;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'Usuário não autenticado.'; END IF;
  IF NOT public.can_perform_action('manage_downtime_codes', v_uid) THEN
    RAISE EXCEPTION 'Sem permissão para gerenciar códigos de baixa.';
  END IF;
  SELECT * INTO v_before FROM public.downtime_codes WHERE id = _id FOR UPDATE;
  IF v_before IS NULL THEN RAISE EXCEPTION 'Código não encontrado.'; END IF;
  IF _classification NOT IN ('productive','unproductive','unclassified') THEN
    RAISE EXCEPTION 'Classificação inválida.';
  END IF;

  IF v_before.description IS DISTINCT FROM btrim(_description) THEN v_changed := array_append(v_changed,'description'); END IF;
  IF v_before.classification IS DISTINCT FROM _classification THEN v_changed := array_append(v_changed,'classification'); v_sensitive := true; END IF;
  IF v_before.requires_cop_validation IS DISTINCT FROM _requires_cop THEN v_changed := array_append(v_changed,'requires_cop_validation'); v_sensitive := true; END IF;
  IF v_before.is_expurgo IS DISTINCT FROM _is_expurgo THEN v_changed := array_append(v_changed,'is_expurgo'); v_sensitive := true; END IF;
  IF v_before.notes IS DISTINCT FROM NULLIF(btrim(_notes),'') THEN v_changed := array_append(v_changed,'notes'); END IF;
  IF array_length(v_changed,1) IS NULL THEN RETURN; END IF;

  IF v_sensitive AND (_reason IS NULL OR btrim(_reason) = '') THEN
    RAISE EXCEPTION 'Motivo é obrigatório ao alterar classificação, validação COP ou expurgo.';
  END IF;

  UPDATE public.downtime_codes
    SET description = btrim(_description),
        classification = _classification,
        requires_cop_validation = _requires_cop,
        is_expurgo = _is_expurgo,
        notes = NULLIF(btrim(_notes),'')
    WHERE id = _id RETURNING * INTO v_after;

  SELECT id INTO v_actor_profile FROM public.user_profiles WHERE auth_user_id = v_uid;
  INSERT INTO public.user_audit_log (actor_user_id, actor_profile_id, action, target_downtime_code_id, details)
  VALUES (v_uid, v_actor_profile, 'downtime_code_updated', _id,
    jsonb_build_object('reason', _reason, 'changed_fields', to_jsonb(v_changed),
      'before', jsonb_build_object('description',v_before.description,'classification',v_before.classification,'requires_cop_validation',v_before.requires_cop_validation,'is_expurgo',v_before.is_expurgo,'notes',v_before.notes),
      'after',  jsonb_build_object('description',v_after.description,'classification',v_after.classification,'requires_cop_validation',v_after.requires_cop_validation,'is_expurgo',v_after.is_expurgo,'notes',v_after.notes)));
END;
$$;

CREATE OR REPLACE FUNCTION public.rpc_downtime_code_set_active(
  _id uuid, _active boolean, _reason text
) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_uid uuid := auth.uid(); v_actor_profile uuid; v_before public.downtime_codes;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'Usuário não autenticado.'; END IF;
  IF NOT public.can_perform_action('manage_downtime_codes', v_uid) THEN
    RAISE EXCEPTION 'Sem permissão para gerenciar códigos de baixa.';
  END IF;
  IF _reason IS NULL OR btrim(_reason) = '' THEN RAISE EXCEPTION 'Motivo é obrigatório.'; END IF;
  SELECT * INTO v_before FROM public.downtime_codes WHERE id = _id FOR UPDATE;
  IF v_before IS NULL THEN RAISE EXCEPTION 'Código não encontrado.'; END IF;
  IF v_before.active = _active THEN RETURN; END IF;
  UPDATE public.downtime_codes SET active = _active WHERE id = _id;
  SELECT id INTO v_actor_profile FROM public.user_profiles WHERE auth_user_id = v_uid;
  INSERT INTO public.user_audit_log (actor_user_id, actor_profile_id, action, target_downtime_code_id, details)
  VALUES (v_uid, v_actor_profile,
    CASE WHEN _active THEN 'downtime_code_activated' ELSE 'downtime_code_deactivated' END, _id,
    jsonb_build_object('reason',_reason,'before',jsonb_build_object('active',v_before.active),'after',jsonb_build_object('active',_active)));
END;
$$;