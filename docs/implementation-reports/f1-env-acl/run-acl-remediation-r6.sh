#!/usr/bin/env bash
# =====================================================================
# run-acl-remediation-r6.sh
# F1-ENV.1.4B-ACL-REMEDIATION-PLAN-R6
#
# NATUREZA: PROPOSTO. NAO EXECUTADO. NAO AUTORIZADO.
#
# ENTRYPOINT UNICO ADMITIDO para acl-remediation-r6.sql.
# Executar o SQL diretamente (psql manual, editor, console) NAO e um
# procedimento de execucao autorizado: sem --single-transaction o script
# pode operar em AUTOCOMMIT e persistir mutacoes parciais.
#
# O wrapper valida HOMOLOG_DATABASE_URL com 12 asserçoes (gate URI 12/12)
# SEM imprimir, mascarar parcialmente, registrar ou interpolar o segredo
# em qualquer mensagem. Apenas resultados booleanos sao emitidos.
# =====================================================================
set -Eeuo pipefail
IFS=$'\n\t'

# Nunca ecoar comandos: evita vazamento do segredo em xtrace.
set +x

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
SQL_FILE="${SCRIPT_DIR}/acl-remediation-r6.sql"

HOMOLOG_REF='fqqffqfsqjxiklizuqto'
PROD_REF='fipyeknmajdkihuowrpk'

fail_count=0
ok_count=0

assert() { # assert <n> <descricao> <0|1>
  if [ "$3" = "1" ]; then
    printf 'URI-GATE %02d/12 OK    %s\n' "$1" "$2"
    ok_count=$((ok_count + 1))
  else
    printf 'URI-GATE %02d/12 FALHA %s\n' "$1" "$2"
    fail_count=$((fail_count + 1))
  fi
}

b() { if [ "$1" = "0" ]; then echo 1; else echo 0; fi; }   # exit-code -> booleano

# ---------------------------------------------------------------------
# 1. variavel presente
# ---------------------------------------------------------------------
if [ "${HOMOLOG_DATABASE_URL+set}" = "set" ]; then
  assert 1 'variavel HOMOLOG_DATABASE_URL definida' 1
else
  assert 1 'variavel HOMOLOG_DATABASE_URL definida' 0
  printf 'ABORTADO: 12/12 nao atingido (ok=%d falhas=%d). Nenhum psql executado.\n' \
    "$ok_count" "$fail_count" >&2
  exit 2
fi

U="${HOMOLOG_DATABASE_URL}"

# ---------------------------------------------------------------------
# 2..12 — todas as verificacoes operam sobre "$U" em memoria.
#         Nenhum ramo imprime, trunca ou mascara o conteudo.
# ---------------------------------------------------------------------

# 2. nao vazia
[ -n "$U" ] && assert 2 'valor nao vazio' 1 || assert 2 'valor nao vazio' 0

# 3. scheme postgresql
case "$U" in
  postgresql://*) assert 3 'scheme postgresql://' 1 ;;
  *)              assert 3 'scheme postgresql://' 0 ;;
esac

# 4. referencia de homologacao presente
case "$U" in
  *"$HOMOLOG_REF"*) assert 4 'referencia de homologacao presente' 1 ;;
  *)                assert 4 'referencia de homologacao presente' 0 ;;
esac

# 5. referencia produtiva ausente
case "$U" in
  *"$PROD_REF"*) assert 5 'referencia produtiva ausente' 0 ;;
  *)             assert 5 'referencia produtiva ausente' 1 ;;
esac

# 6. host de Session Pooler
case "$U" in
  *"@aws-"*".pooler.supabase.com:"*) assert 6 'host de Session Pooler' 1 ;;
  *)                                 assert 6 'host de Session Pooler' 0 ;;
esac

# 7. porta 5432 (Session Pooler; 6543 = Transaction Pooler, proibido)
case "$U" in
  *":5432/"*) assert 7 'porta 5432' 1 ;;
  *)          assert 7 'porta 5432' 0 ;;
esac

# 8. database postgres
case "$U" in
  *"/postgres") assert 8 'database postgres' 1 ;;
  *)            assert 8 'database postgres' 0 ;;
esac

# 9. exatamente um caractere '@'
at_count="$(printf '%s' "$U" | tr -cd '@' | wc -c | tr -d ' ')"
[ "$at_count" = "1" ] && assert 9 'exatamente um caractere @' 1 \
                      || assert 9 'exatamente um caractere @' 0

# 10. nenhum placeholder
ph=0
for token in 'YOUR' 'your' 'PASSWORD' 'password' '<' '>' '[' ']' '{' '}' \
             'xxxx' 'XXXX' 'CHANGE' 'change-me' 'REPLACE' 'example' 'EXAMPLE'; do
  case "$U" in *"$token"*) ph=1 ;; esac
done
[ "$ph" = "0" ] && assert 10 'nenhum placeholder' 1 || assert 10 'nenhum placeholder' 0

# 11. nenhuma aspa (simples ou dupla)
case "$U" in
  *"'"*|*'"'*) assert 11 'nenhuma aspa' 0 ;;
  *)           assert 11 'nenhuma aspa' 1 ;;
esac

# 12. nenhum espaco / tab / quebra de linha
if printf '%s' "$U" | LC_ALL=C grep -q '[[:space:]]'; then
  assert 12 'nenhum espaco, tab ou quebra de linha' 0
else
  assert 12 'nenhum espaco, tab ou quebra de linha' 1
fi
# Reforco explicito: comprimento de uma unica linha == comprimento total
lines="$(printf '%s' "$U" | wc -l | tr -d ' ')"
if [ "$lines" != "0" ]; then
  printf 'URI-GATE 12/12 FALHA quebra de linha detectada\n'
  fail_count=$((fail_count + 1))
fi

# ---------------------------------------------------------------------
# Veredito do gate: somente 12/12 libera a execucao
# ---------------------------------------------------------------------
if [ "$fail_count" -ne 0 ] || [ "$ok_count" -ne 12 ]; then
  printf 'ABORTADO: gate URI %d/12 (falhas=%d). Nenhum psql executado.\n' \
    "$ok_count" "$fail_count" >&2
  exit 2
fi
printf 'GATE URI 12/12 OK — prosseguindo.\n'

# ---------------------------------------------------------------------
# Gate do artefato SQL
# ---------------------------------------------------------------------
[ -f "$SQL_FILE" ] || { printf 'ABORTADO: SQL ausente: %s\n' "$SQL_FILE" >&2; exit 3; }

if LC_ALL=C grep -Eiq '^[[:space:]]*(BEGIN|COMMIT|ROLLBACK|SAVEPOINT)\b' "$SQL_FILE"; then
  printf 'ABORTADO: SQL contem controle transacional proprio.\n' >&2
  exit 4
fi
if LC_ALL=C grep -Eiq '^[[:space:]]*GRANT\b' "$SQL_FILE"; then
  printf 'ABORTADO: SQL contem GRANT.\n' >&2
  exit 5
fi

# ---------------------------------------------------------------------
# Execucao — sempre com --single-transaction e ON_ERROR_STOP=1.
# O segredo e passado como argumento direto, nunca interpolado em log.
# ---------------------------------------------------------------------
exec psql "$HOMOLOG_DATABASE_URL" -X --no-psqlrc \
  -v ON_ERROR_STOP=1 --single-transaction \
  -f "$SQL_FILE"
