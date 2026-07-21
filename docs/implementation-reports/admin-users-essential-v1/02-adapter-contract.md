# Admin Essencial v1-r2 — Contrato do adaptador

Arquivo: `src/lib/api/admin-essential-users.functions.ts`.

## Superfície pública

- `listEssentialUsers()` → `EssentialUserRow[]` (leitura de usuários e
  técnicos vinculados; **somente leitura** dos vínculos).
- `changeUserRole({ target_profile_id, new_role, reason })`.
- `disableUser({ target_profile_id, reason })`.
- `reactivateUser({ target_profile_id, reason })`.

`new_role` aceita **apenas** `admin | gerencia | coordenacao | supervisao`.
Roles legadas (`supervisor`, `consulta`) nunca são oferecidas como destino.

## Tipos

```ts
export type AssignableRole = "admin" | "gerencia" | "coordenacao" | "supervisao";
export type LegacyRole = "supervisor" | "consulta";
export type AnyRole = AssignableRole | LegacyRole;
export type UserStatus = "active" | "pending" | "disabled";

interface EssentialUserRow {
  profile_id: string;
  auth_user_id: string;
  email: string;
  full_name: string | null;
  role: AnyRole;
  role_is_legacy: boolean;
  status: UserStatus;
  created_at: string;
  updated_at: string;
  last_login_at: string | null;
  technicians: EssentialAssignedTechnician[]; // somente leitura
}

interface MutationResult {
  ok: true;
  noop: boolean;
  reason_code: string | null;
  target_profile_id: string | null;
  before: Record<string, string | null> | null;
  after: Record<string, string | null> | null;
}
```

## Validação estrita do envelope das RPCs

`normalizeMutation` **não assume sucesso**. Rejeita como
`rpc_response_invalid` quando:

- resposta for `null`;
- resposta não for objeto (ou for array);
- `ok` não for exatamente `true`;
- `noop` não for `boolean`;
- `reason_code` não for `string` ou `null`;
- `target_profile_id` não for `string` ou `null`;
- `before` / `after` não forem objeto ou `null`.

`translateRpcError` converte `rpc_response_invalid` em
`"Não foi possível confirmar o resultado da operação."` e nunca dispara
toast de sucesso para resposta inválida. Erros brutos são registrados no
console do servidor e nunca vazam para a UI.

## Tradução de erros das RPCs

| Erro bruto                            | Mensagem exibida ao operador |
| ------------------------------------- | --------------------------- |
| `rpc_response_invalid`                | Não foi possível confirmar o resultado da operação. |
| `admin_pool_would_be_empty`           | Operação bloqueada: deixaria o sistema sem administrador ativo. |
| `forbidden_actor` / `unauthenticated` | Acesso não autorizado. |
| `target_not_found`                    | Usuário-alvo não encontrado. |
| `role_not_assignable`                 | Perfil de destino inválido. |
| `reason_length_invalid`               | Motivo obrigatório entre 3 e 500 caracteres. |
| `reactivate_transition_forbidden`     | Usuários com acesso pendente devem concluir o primeiro acesso; não podem ser reativados por esta ação. |
| `status_transition_invalid`           | Transição de status não permitida. |

## Vínculos de técnicos
Vínculos são **somente leitura** no Admin Essencial. O gerenciamento
(inclusão/remoção) permanece em `/team` via `team-management.functions.ts`.
O adaptador não expõe (e nunca chamou nesta rodada) `assignTechniciansBatch`
ou `unassignTechnician`.
