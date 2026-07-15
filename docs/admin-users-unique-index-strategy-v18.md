# admin-users-unique-index-strategy-v18.md (fatia r3-a.2)

## Estratégia r3-a.2

- `public.user_roles` recebe **duas** unicidades:
  `UNIQUE(user_id)` e `UNIQUE(user_profile_id)`, mas somente **após** a
  migração real do §C.2:
  1. bloqueio de linhas órfãs (`user_id` sem `auth.users`);
  2. bloqueio de zero e múltiplas correspondências entre
     `user_roles.user_id` e `user_profiles.auth_user_id`. **Query
     canônica** (revisão r3-a.2, correção 2) — `LEFT JOIN` agrupado por
     `ur.id` com `HAVING count(p.id) <> 1`, única forma capaz de detectar
     zero-match. O `INNER JOIN` usado no r3-a.1 não contava linhas sem
     nenhum perfil correspondente e por isso foi substituído:

     ```sql
     SELECT count(*)
     INTO v_ambiguous
     FROM (
       SELECT ur.id
       FROM public.user_roles ur
       LEFT JOIN public.user_profiles p
         ON p.auth_user_id = ur.user_id
       WHERE ur.user_profile_id IS NULL
       GROUP BY ur.id
       HAVING count(p.id) <> 1
     ) d;

     IF v_ambiguous > 0 THEN
       RAISE EXCEPTION
         'user_roles: % linhas sem correspondência única em user_profiles.auth_user_id',
         v_ambiguous;
     END IF;
     ```
  3. backfill de `user_profile_id` por correspondência exata entre
     `user_roles.user_id` e `user_profiles.auth_user_id`;
  4. bloqueio quando `user_id` e `user_profile_id` representam pessoas
     diferentes;
  5. **confirmação explícita** de que nenhum `user_profile_id`
     permaneceu `NULL` após o backfill (`PERFORM 1 ... IS NULL`); só
     então `ALTER COLUMN user_profile_id SET NOT NULL`;
  6. só então `ADD CONSTRAINT ... UNIQUE (user_id)` e `UNIQUE (user_profile_id)`.
- Antes do `ADD CONSTRAINT`, o mesmo bloco conta duplicatas. Se existirem,
  aborta com `RAISE EXCEPTION` (ERRCODE `23505`). **Nunca** deduplica
  por DELETE.
- Migração da FK: a FK de `user_id` para `auth.users` é inventariada; se
  vier com `ON DELETE CASCADE` (`confdeltype='c'`), é dropada e recriada
  sem cascade. Nenhuma linha é apagada.
- Preservação de roles antigas passa por `public.user_role_history` (via
  A5), nunca por remoção de linhas em `user_roles`.
- §M revoga DELETE em `public.user_roles` para todos os papéis (S4). O §R
  (com o bloqueio explícito removido apenas em r3-d) confere que
  `information_schema.role_table_grants` não tem nenhum grant DELETE
  nessa tabela.

## metadata_incidents (item 6 do r3-a.1)

- `admin_internal.metadata_incidents` deixa de ter `UNIQUE(invitation_id)`;
  o índice passa a ser não-único (`ix_metadata_incidents_invitation`).
  Um mesmo convite pode gerar múltiplos incidentes históricos e o próprio
  handler `EXCEPTION` insere sem conflito possível.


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
