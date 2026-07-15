# admin-users-first-access-audit.md — fluxo pending → active

## Diagrama

```
[login OAuth]
    │
    ▼
supabase.auth.getUser()  → auth.uid()
    │
    ▼
rpc_get_my_access_state()  (R1)
    │
    ├── status='disabled' → is_blocked=true → BlockedScreen
    ├── status='active'   → app normal
    └── status='pending'  → needs_first_access=true
                            │
                            ▼
                rpc_admin_user_finalize_first_access() (A17)
                            │
                            ├── advisory_xact_lock KEY_ADMIN_POOL
                            ├── SELECT ... FOR UPDATE profile
                            ├── UPDATE status='active', last_login_at=now()
                            ├── INSERT user_roles ON CONFLICT DO NOTHING
                            ├── INSERT user_audit_log('user_first_access_finalized')
                            └── return { ok:true, noop:false }
                            │
                            ▼
                invalidate query cache → R1 novamente → active
```

## Auditoria emitida

- `user_first_access_finalized` no `user_audit_log`, com `actor_user_id = auth.uid()`, `actor_profile_id = próprio perfil`, `target_user_profile_id = próprio perfil`.
- Idempotência: chamada em `status='active'` retorna `{ ok:true, noop:true }` sem emitir auditoria.

## Segurança

- A17 rejeita `disabled` com ERRCODE 42501.
- A17 é `SECURITY DEFINER` mas atua **exclusivamente** sobre `auth.uid()`, sem parâmetros.
- Concorrência: `fn_lock_admin_pool` + `FOR UPDATE` na linha do perfil evita corrida.

## R1 sem `is_active_profile`

R1 **não** exige perfil ativo. Retorna dados mínimos para `pending`, `active` e `disabled`. Não expõe outros usuários (WHERE `auth_user_id = auth.uid()`).

Fim.
