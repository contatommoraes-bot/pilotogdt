# admin-users-unique-index-strategy-v18.md

## user_roles (B3, B4)

- `UNIQUE (user_id)` — 1:1 estrito auth.user → role.
- `UNIQUE (user_profile_id)` — 1:1 estrito perfil → role.
- Preflight em §C.2 detecta ausência dessas unicidades e documenta o passo
  real (dedup por `MAX(granted_at)`) antes de aplicar. A migration v18 é
  inerte; o passo real é conduzido em janela operacional distinta.

## admin_internal.user_invitation_requests (B5)

- `UNIQUE (idempotency_key) WHERE idempotency_key IS NOT NULL` (replay seguro).
- `UNIQUE (email) WHERE state = 'reserved'` (uma reserva ativa por email).
- `PRIMARY KEY (id)`.

## Ops

- `user_status_change_ops`: `UNIQUE(target_profile_id) WHERE state='started'`,
  `UNIQUE(idempotency_key) WHERE idempotency_key IS NOT NULL`.
- `user_auth_pending_ops`: análogo.
- `user_access_link_ops`: `UNIQUE(target_profile_id, link_kind) WHERE state='started'`.

## admin_internal.metadata_incidents

- `UNIQUE(invitation_id)` — permite `ON CONFLICT ... DO UPDATE`.

Fim.
