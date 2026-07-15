# admin-users-v17-manifest.md — Manifesto do Pacote v17

**Status:** documento inerte. **Nada aprovado, nada executado.**
**Substitui:** v1..v16 integralmente.
**Formato de revisão:** `admin-users-v17-review.zip` na raiz do repositório.

## Arquivos do pacote v17 (todos sob `docs/`)

| # | Arquivo                                                | Endereça bloqueadores |
|---|--------------------------------------------------------|-----------------------|
| 1 | admin-users-v17-plan.md                                | B1..B22 (mapa)        |
| 2 | admin-users-migration-v17.sql                          | B1..B22 (SQL integral)|
| 3 | admin-users-server-functions-v17.md                    | B14, B15, B16, B17    |
| 4 | admin-users-role-baseline-v17.md                       | B19                   |
| 5 | admin-users-extra-permissions-schema-v17.md            | B20                   |
| 6 | admin-users-policies-snapshot-v17.md                   | B21                   |
| 7 | admin-users-test-plan-v17.md                           | B22                   |
| 8 | admin-users-audit-registry-preview-v17.md              | B18                   |
| 9 | admin-users-baseline-check-v17.md                      | B22                   |
|10 | admin-users-acl-snapshot-v17.md                        | B7, B8                |
|11 | admin-users-triggers-audit-v17.md                      | B2, B18               |
|12 | admin-users-unique-index-strategy-v17.md               | B3, B11, B18          |
|13 | admin-users-role-decisions-v17.md                      | B3, B4, B9, B10, B14  |
|14 | admin-users-first-access-audit-v17.md                  | B6                    |
|15 | admin-users-admin-unconfirmed-v17.md                   | B10                   |
|16 | admin-users-role-repair-v17.sql (inerte, isolado)      | operacional           |
|17 | admin-users-v17-manifest.md (este arquivo)             | índice                |

## Cinco UUIDs homologados (mantidos intactos)

Registrados no checkpoint 14/07/2026:
- `<UUID#1>` — operational_area principal
- `<UUID#2>` — service_group homologado
- `<UUID#3>` — technician âncora
- `<UUID#4>` — route âncora
- `<UUID#5>` — user_profile admin âncora

Os valores literais permanecem nos registros de checkpoint; o v17 é
integralmente inerte e não altera nenhum deles.

## Checkpoint vs. snapshot

| item             | checkpoint 14/07/2026 | snapshot atual | delta   |
|------------------|-----------------------|----------------|---------|
| technicians      | 56                    | 56             | 0       |
| raw_attendances  | 8.930                 | 8.930          | 0       |
| operational_visits| 5.964                | 5.964          | 0       |
| operational_areas| 5                     | 5              | 0       |
| routes           | 134                   | 135            | **+1**  |
| route_waypoints  | 1.107                 | 1.118          | **+11** |

Os deltas em `routes`/`route_waypoints` decorrem de atividade operacional
legítima entre janelas de snapshot e **não** foram produzidos pelo pacote
v17 — todos os arquivos deste pacote estão em `docs/` e nenhum SQL foi
aplicado.

## Diff esperado

- Todos os novos arquivos: `docs/*-v17.*`.
- ZIP: `admin-users-v17-review.zip` (raiz).
- Nenhuma alteração em `supabase/migrations/`, `src/`, `.env` ou configs.

## Confirmações (auditáveis por `git diff`)

- diff --raw = apenas `docs/*-v17.*` + `admin-users-v17-review.zip`.
- src/ intacto.
- supabase/migrations/ intacto.
- Nenhuma execução de RPC/DDL/DML.

Fim.
