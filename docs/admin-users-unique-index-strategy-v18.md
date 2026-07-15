# admin-users-unique-index-strategy-v18.md (fatia r3-a)

## Estratégia r3-a

- `public.user_roles` recebe **duas** unicidades:
  `UNIQUE(user_id)` e `UNIQUE(user_profile_id)`.
- Antes de qualquer `ALTER TABLE ADD CONSTRAINT`, o bloco `$ur_uniq$` em
  §C.2 conta duplicatas. Se existirem, aborta com `RAISE EXCEPTION`
  (ERRCODE `23505`). **Não** deduplica por DELETE.
- Preservação de roles antigas passa por `public.user_role_history` (via
  A5), nunca por remoção de linhas em `user_roles`.
- §M revoga DELETE em `public.user_roles` para todos os papéis (S4). O §R
  desta fatia confere que `information_schema.role_table_grants` não tem
  nenhum grant DELETE nessa tabela.

## Outras unicidades relevantes

- `admin_internal.user_invitation_requests`:
  - `uq_invitation_reserved_email_active` sobre `(email)` onde
    `state='reserved'` — impede duas reservas ativas para o mesmo e-mail.
  - `uq_invitation_idempotency` sobre `(idempotency_key)` onde a coluna
    não é NULL — garante replay determinístico.
- `public.user_op_attempts` (novo em r3-a):
  - `UNIQUE (parent_table, parent_op_id, attempt_no)` — série linear de
    tentativas por op-pai (S12).
  - `uq_user_op_attempts_idem` sobre `(idempotency_key)` — replay externo
    determinístico.

## Fora do escopo r3-a

Endurecimento de constraints terminais em `user_invitation_requests`
(S22) e demais unicidades ligadas às 12 RPCs faltantes ficam para r3-b.

Fim.
