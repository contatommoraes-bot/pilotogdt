# Relatório 1 — Sumário de Escopo (Admin Essencial v1)

## Objetivo
Desbloquear a construção dos módulos Controlador e Supervisor entregando a tela
**Admin / Usuários — Essencial v1** com listagem, alteração de perfil,
desativação, reativação e vínculo/desvínculo de técnicos, sem aplicar
migrations no banco remoto e sem tocar em user_status_change_ops,
user_op_attempts, convites, Auth ban/unban, retries, watchdog ou reconciliação.

## Decisões congeladas
- **B1 — Autoridade temporária:** `user_profiles.role` + `user_profiles.status`.
  Encapsulada no adaptador `src/lib/api/admin-essential-users.functions.ts`.
  Nenhum componente de UI lê `user_profiles` diretamente.
- **B2 — Migration aditiva:** três RPCs `SECURITY DEFINER` com advisory lock
  `738001`, gravadas em `docs/migrations/…_admin_essential_v1_rpcs.sql`.
  **Não aplicadas.**
- **B3 — Auditoria:** reutiliza `public.user_audit_log` com actions
  `user_role_changed`, `user_disabled`, `user_enabled` e contrato
  `{source, reason, before, after}` em `details`.

## Roles
- **Atribuíveis:** admin, gerencia, coordenacao, supervisao.
- **Legadas (exibir, não oferecer):** supervisor, consulta.

## Entregas de código
- `src/lib/api/admin-essential-users.functions.ts` (adaptador + mutações).
- `src/pages/AdminUsersEssential.tsx` (UI).
- `src/routes/_authenticated/admin-users.tsx` (rota `/admin-users`).

## Entregas documentais
- `docs/migrations/20260721120000_admin_essential_v1_rpcs.sql` (não aplicada).
- Relatórios 1–5 em `docs/implementation-reports/admin-users-essential-v1/`.

## Fora de escopo (explicitamente)
- Aplicação da migration.
- Convite / reset de senha (permanecem em `/users`).
- Supabase Auth ban/unban.
- Reconciliação, retries, watchdog, current_attempt_id, r3-b.3.14.
