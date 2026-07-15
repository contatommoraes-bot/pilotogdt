# admin-users-triggers-audit-v17.md

## Triggers preservados

- `trg_user_profiles_updated_at` (BEFORE UPDATE)
- `trg_uta_updated_at` (BEFORE UPDATE em user_technician_assignments)
- `trg_audit_user_profile` (AFTER INSERT/UPDATE/DELETE) — envelope full (B18)
- `trg_audit_uta` (AFTER INSERT/UPDATE/DELETE)

## Triggers novos (v17)

- `trg_on_auth_user_created` em `auth.users`: chama
  `admin_internal.consume_invitation()`. Executa perfil+role+auditoria+reserva
  em uma única transação (B2).
- `trg_registry_guard` em `user_audit_log`: BEFORE INSERT — rejeita action fora
  do registry e envelope > 10KB.
- `trg_mutation_source_guard` em `user_audit_log`: BEFORE INSERT OR UPDATE OR
  DELETE — rejeita UPDATE/DELETE sempre; rejeita INSERT sem
  `admin_internal.mark_mutation_source()` na mesma transação.
- `trg_user_role_history_append_only`: BEFORE UPDATE OR DELETE — sempre rejeita.

## Ordem de instalação em §Q.1

1. Seed do `audit_action_registry`.
2. Anexo do `trg_registry_guard` e `trg_mutation_source_guard`.

Antes disso, INSERTs internos usados pelo seed operacional (§H trigger de
consume) já executam com o registry populado.

Fim.
