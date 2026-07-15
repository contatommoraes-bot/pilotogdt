# admin-users-triggers-audit-v18.md (fatia r3-a)

Triggers implementados nesta fatia r3-a.

## §H — `trg_on_auth_user_created` (auth.users)

`AFTER INSERT ON auth.users FOR EACH ROW EXECUTE FUNCTION
admin_internal.consume_invitation()`.

Corpo atualizado nesta fatia (ver `admin-users-first-access-audit-v18.md`):

- Copia `confirm_admin_change` para `first_access_admin_confirmed` quando
  a role convidada é `admin` (S6).
- `attempts` **não** é incrementado aqui; incremento vive na tentativa
  externa real (r3-b).
- `INSERT INTO user_audit_log` preenche `actor_user_id` **e**
  `actor_profile_id` (autoria completa).

## §C.5.1 — `trg_user_op_attempts_terminal_guard` (S12)

`BEFORE UPDATE ON public.user_op_attempts FOR EACH ROW EXECUTE FUNCTION
admin_internal.op_attempts_terminal_guard()`.

- Bloqueia alteração de linhas em estado terminal
  (`confirmed|failed|abandoned`). Attempts são append-only por estado
  terminal; retries geram nova linha na tabela.

## §C.3 — `trg_user_role_history_append_only` (mantido do v18 base)

`BEFORE UPDATE OR DELETE ON public.user_role_history FOR EACH ROW EXECUTE
FUNCTION admin_internal.deny_mutation()`.

## Fora do escopo desta fatia

Guards de mutação nas tabelas-fonte (`user_profiles`, `user_roles`,
`user_role_history`, `user_extra_permissions`, ops), triggers históricos
adaptados (`trg_audit_*_fn`), `registry_guard` completo — todos vão para
r3-c.

Fim.
