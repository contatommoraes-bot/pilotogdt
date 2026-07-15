# admin-users-extra-permissions-schema-v18.md

Whitelist fechada (B20). Todas aplicáveis **somente** a `coordenacao`.

| permission              | applies_to_roles | ui_actionable |
|-------------------------|------------------|:-------------:|
| manage_technicians      | {coordenacao}    | TRUE          |
| manage_downtime_codes   | {coordenacao}    | FALSE         |
| manage_service_groups   | {coordenacao}    | FALSE         |

- Apenas `manage_technicians` é `ui_actionable=true`; as outras duas são
  concedidas apenas via RPC administrativa e ficam ocultas na UI.
- A5 (`rpc_admin_user_change_role`) revoga (soft) extras incompatíveis com a
  role destino, auditando cada uma.

Fim.

---

## Revisão r2 — Emendas ao v18

### r2 — Extras (S21)

| permission                | applies_to_roles | ui_actionable |
|---------------------------|------------------|:-------------:|
| manage_technicians        | {coordenacao}    | TRUE          |
| manage_downtime_codes     | {coordenacao}    | FALSE         |
| manage_service_groups     | {coordenacao}    | FALSE         |

`manage_downtime_codes` foi movida para extras porque Coordenação deixou de tê-la na whitelist (S21). Continua concedida apenas via RPC administrativa; permanece oculta na UI.
