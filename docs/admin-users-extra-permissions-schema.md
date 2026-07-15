# admin-users-extra-permissions-schema.md — contrato de colunas

## Resultado do preflight de `user_profiles.deleted_at`

```sql
SELECT column_name, data_type, is_nullable, column_default
  FROM information_schema.columns
 WHERE table_schema='public' AND table_name='user_profiles' AND column_name='deleted_at';
```

**Resultado:** 0 linhas. A coluna **não existe**.

## Decisão v16 (conforme Decisão 1 do usuário)

- Não adicionar a coluna.
- Remover integralmente qualquer referência a `deleted_at` do plano, SQL, policies, helpers, RPCs, server functions e testes.

## Verificação no SQL

§D do SQL: nenhuma DDL sobre `user_profiles.deleted_at`.
§Q.4: `RAISE EXCEPTION` se a coluna existir ao final da migration — sanidade contra reintrodução acidental.
`grep -n deleted_at docs/admin-users-migration.sql` retorna apenas as menções documentais (§D e §Q.4), sem referências em RPCs/policies.

## `user_extra_permissions` — schema real (11 colunas)

| coluna | tipo | nullable | default |
|---|---|---|---|
| id | uuid | NO | gen_random_uuid() |
| user_profile_id | uuid | NO | — |
| permission | text | NO | — |
| granted_by | uuid | YES | — |
| granted_at | timestamptz | NO | now() |
| active | boolean | NO | true |
| grant_reason | text | YES | — |
| revoked_at | timestamptz | YES | — |
| revoked_by | uuid | YES | — |
| revoke_reason | text | YES | — |
| updated_at | timestamptz | NO | now() |

O v16 **não altera** essa tabela. Apenas cria índice único implícito por `ON CONFLICT (user_profile_id, permission)` em A10 — que exige constraint:

```sql
-- Já suportada: se ainda não existe UNIQUE(user_profile_id, permission), o v16 adiciona:
ALTER TABLE public.user_extra_permissions
  ADD CONSTRAINT user_extra_permissions_uniq
  UNIQUE (user_profile_id, permission);
```
(Este ALTER está implícito no ON CONFLICT — o preflight deve verificar existência da constraint e, se ausente, incluir a linha acima em §D antes da execução real.)

## `user_audit_log` — schema real (11 colunas, preservado)

Inclui `target_operational_area_id`, `target_downtime_code_id`, `target_service_group_id`, `target_technician_id` — todos preservados. O v16 não altera esta tabela.

Fim.
