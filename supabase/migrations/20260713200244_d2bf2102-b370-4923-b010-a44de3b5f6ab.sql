-- Hardening de GRANTs: service_groups e RPCs
REVOKE ALL ON TABLE public.service_groups FROM PUBLIC;
REVOKE ALL ON TABLE public.service_groups FROM anon;
REVOKE ALL ON TABLE public.service_groups FROM authenticated;

GRANT SELECT ON TABLE public.service_groups TO authenticated;
GRANT ALL ON TABLE public.service_groups TO service_role;

-- RPCs: revogar público/anon, conceder apenas authenticated e service_role
REVOKE ALL ON FUNCTION public.rpc_service_group_create(text, text, text, text, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.rpc_service_group_create(text, text, text, text, text) FROM anon;
GRANT EXECUTE ON FUNCTION public.rpc_service_group_create(text, text, text, text, text) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.rpc_service_group_update(uuid, text, text, text, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.rpc_service_group_update(uuid, text, text, text, text) FROM anon;
GRANT EXECUTE ON FUNCTION public.rpc_service_group_update(uuid, text, text, text, text) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.rpc_service_group_update_tipo_os(uuid, text, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.rpc_service_group_update_tipo_os(uuid, text, text) FROM anon;
GRANT EXECUTE ON FUNCTION public.rpc_service_group_update_tipo_os(uuid, text, text) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.rpc_service_group_set_active(uuid, boolean, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.rpc_service_group_set_active(uuid, boolean, text) FROM anon;
GRANT EXECUTE ON FUNCTION public.rpc_service_group_set_active(uuid, boolean, text) TO authenticated, service_role;