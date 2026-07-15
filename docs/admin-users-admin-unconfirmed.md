# admin-users-admin-unconfirmed.md — Admins não confirmados no Auth

## Preflight

Query a executar contra `auth.users` (via service_role em preflight read-only):

```sql
SELECT p.id, p.email, p.role, u.id AS auth_id, u.email_confirmed_at
  FROM public.user_profiles p
  LEFT JOIN auth.users u ON u.id = p.auth_user_id
 WHERE p.role='admin' AND p.status='active';
```

## Resultado esperado no preflight v16

Nenhum admin ativo pode estar com `email_confirmed_at IS NULL`. Se a query retornar linhas, o v16 **não implementa** — a situação é reportada antes de qualquer ação.

## Comportamento v16 se surgir admin não confirmado

Não é criado nenhum caminho automático de "auto-confirmação" no v16. Se ocorrer:
1. `rpc_admin_user_finalize_first_access` (A17) só age quando o próprio Auth user já está autenticado (`auth.uid()` presente).
2. Um admin sem email confirmado não consegue fazer login e, portanto, não consegue chamar A17.
3. Regularização exige geração manual de link via A8+C6 pelo outro admin ativo.

## Cenário de "único admin não confirmado"

Não observado no preflight (há 2 admins ativos). Se isso mudasse antes da execução, o v16 seria retido e a decisão escalada — nenhuma cláusula do plano permite bypass.

Fim.
