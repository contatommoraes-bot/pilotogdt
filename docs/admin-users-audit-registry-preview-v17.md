# admin-users-audit-registry-preview-v17.md

Registry global de actions do `user_audit_log`. Guarda a integridade via
`trg_registry_guard` **anexado somente após o seed** (B18).

## Actions cobertas no v17

Novas + históricas. Cobertura garantida pelo teste T10 do plano de testes.

### Históricas (16 observadas em preflight)

- user_profile_created
- user_profile_updated
- user_role_granted
- user_role_revoked
- user_status_changed
- user_extra_permission_granted
- user_extra_permission_revoked
- user_technician_assignment_created
- user_technician_assignment_removed
- user_invited (legado)
- user_first_access
- user_password_reset_requested
- user_disabled
- user_enabled
- user_full_name_updated
- user_manual_reconcile

### Novas (v17)

Ver §O do SQL: 21 actions adicionais (`user_invited`, `user_first_access_completed`,
`user_role_changed`, `user_status_change_requested`, ...).

## Envelope full (B18)

Todo INSERT deve conter `envelope` com chaves:
- `reason` (TEXT, obrigatório)
- `before` (JSONB, pode ser NULL)
- `after` (JSONB, pode ser NULL)
- `changed_fields` (TEXT[], pode ser [])

Limites:
- Tamanho serializado ≤ 10KB (rejeitado no guard).
- Profundidade ≤ 6 níveis (verificação de aplicação — o guard rejeita por
  tamanho como salvaguarda mínima).

## Mutation source guard (B18)

INSERT em `user_audit_log` só é aceito se a mesma transação já executou
`admin_internal.mark_mutation_source()`. UPDATE/DELETE são sempre rejeitados.

Fim.
