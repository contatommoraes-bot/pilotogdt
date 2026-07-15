# admin-users-extra-permissions-schema-v17.md

Whitelist de permissões extras (B20). Aplica-se sobre a role autoritativa em
`user_roles` e é usada pelo A5 para revogar extras incompatíveis com a role
destino.

## Schema

```sql
CREATE TABLE public.extra_permissions_whitelist (
  permission        TEXT PRIMARY KEY,
  description       TEXT NOT NULL,
  applies_to_roles  app_role[] NOT NULL,
  ui_actionable     BOOLEAN NOT NULL DEFAULT TRUE
);
```

## Seed (v17)

| permission              | description                     | applies_to_roles                       | ui_actionable |
|-------------------------|---------------------------------|----------------------------------------|:-------------:|
| manage_technicians      | Gerenciar técnicos              | {gerencia, coordenacao, supervisao}    |      TRUE     |
| manage_downtime_codes   | Gerenciar códigos downtime      | {gerencia, coordenacao}                |      TRUE     |
| manage_service_groups   | Gerenciar grupos de serviço     | {gerencia}                             |      TRUE     |

Nenhuma outra permissão é aceita — a whitelist é fechada. Extras vigentes fora
desta whitelist são revogadas em A5 (mudança de role) ou em migração de
reparo, nunca implicitamente.

Fim.
