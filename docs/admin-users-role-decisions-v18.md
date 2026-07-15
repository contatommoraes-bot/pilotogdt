# admin-users-role-decisions-v18.md

## Decisões de role

1. Roles válidas: `admin`, `gerencia`, `coordenacao`, `supervisao`,
   `supervisor` (legado), `consulta`.
2. `consulta` não é convidável via A1. Existe apenas para perfis migrados
   sem privilégio operacional.
3. `supervisor` é sinônimo legado de `supervisao`. Ambos recebem a mesma
   whitelist (8 ações) em §O.2. Novos convites devem preferir `supervisao`.
4. Promoção para `admin` exige:
   - `_confirm_admin_change = TRUE` em A5 ou em A1;
   - primeiro acesso confirma `first_access_admin_confirmed = TRUE`;
   - `lock_admin_pool()` antes de qualquer row lock;
   - último admin ativo não pode ser rebaixado, banido ou desabilitado.

## Espelho `user_profiles.role`

- Preenchido pelo trigger `trg_mirror_user_profiles_role` a partir de
  `user_roles.role`. Nunca escrever direto.
- Somente leitura conveniente; fonte autoritativa é `user_roles`.

Fim.
