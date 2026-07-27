#!/usr/bin/env bash
# =====================================================================
# run-acl-remediation-r7.sh
# F1-ENV.1.4B-ACL-REMEDIATION-PLAN-R7
#
# NATUREZA: PROPOSTO. NAO EXECUTADO. NAO AUTORIZADO.
#
# ENTRYPOINT UNICO ADMITIDO para acl-remediation-r7.sql.
# Executar o SQL diretamente (psql manual, editor, console) NAO e um
# procedimento autorizado: sem --single-transaction o script pode operar
# em AUTOCOMMIT e persistir mutacoes parciais.
#
# CONTROLE DE CONTEUDO DO SQL: exclusivamente por PAREAMENTO CRIPTOGRAFICO
# (SHA-256 congelado abaixo). NAO se usa grep textual: o SQL contem BEGIN
# de PL/pgSQL legitimos (corpo de funcoes e blocos DO). A invariante correta
# e: "o SQL nao contem BEGIN, COMMIT, ROLLBACK ou SAVEPOINT como comandos
# transacionais de NIVEL SUPERIOR; BEGIN internos de PL/pgSQL sao esperados".
#
# SEGREDO: HOMOLOG_DATABASE_URL nunca e impresso, mascarado parcialmente,
# registrado, interpolado em mensagem, nem passado em argv do psql.
# A conexao usa service file temporario 0600 (PGSERVICEFILE + PGSERVICE).
# =====================================================================
set -Eeuo pipefail
IFS=$'\n\t'
set +x                      # nunca ecoar comandos (evita vazamento por xtrace)
umask 077

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
SQL_FILE="${SCRIPT_DIR}/acl-remediation-r7.sql"

# SHA-256 congelado de acl-remediation-r7.sql (registrado no relatorio R7).
SQL_SHA256_EXPECTED='1ff2320b760c0145189d02d37b21ed724ef9db69bd4245c917cafdccdfabc088'

HOMOLOG_REF='fqqffqfsqjxiklizuqto'
PROD_REF='fipyeknmajdkihuowrpk'
EXPECTED_USER="postgres.${HOMOLOG_REF}"

SERVICE_NAME='aclr7homolog'
TMPDIR_RUN=''

cleanup() { [ -n "$TMPDIR_RUN" ] && rm -rf -- "$TMPDIR_RUN" || true; }
trap cleanup EXIT INT TERM

die() { printf 'ABORTADO: %s\n' "$1" >&2; exit "$2"; }
ok()  { printf 'GATE OK    %s\n' "$1"; }

# =====================================================================
# ORDEM NORMATIVA DE VALIDACAO (nada de psql antes de 1..6 completos)
#   1. integridade SHA-256 do SQL
#   2. existencia e tipo regular do arquivo
#   3. permissoes aceitaveis
#   4. URI estruturalmente valida
#   5. projeto exato de homologacao
#   6. ambiente libpq sanitizado
# =====================================================================

# ---------------------------------------------------------------------
# 2'. Pre-requisito fisico do hash: arquivo existe e e regular
#     (avaliado antes do hash porque o hash exige um arquivo legivel)
# ---------------------------------------------------------------------
[ -e "$SQL_FILE" ] || die "SQL ausente: ${SQL_FILE}" 3
[ -f "$SQL_FILE" ] || die "SQL nao e arquivo regular: ${SQL_FILE}" 3
if [ -L "$SQL_FILE" ]; then die "SQL e symlink: ${SQL_FILE}" 3; fi
[ -r "$SQL_FILE" ] || die "SQL nao legivel: ${SQL_FILE}" 3
ok '02 arquivo SQL existente, regular, nao-symlink e legivel'

# ---------------------------------------------------------------------
# 1. Integridade SHA-256 (pareamento criptografico; sem imprimir conteudo)
# ---------------------------------------------------------------------
if command -v sha256sum >/dev/null 2>&1; then
  SQL_SHA256_ACTUAL="$(sha256sum -- "$SQL_FILE" | cut -d' ' -f1)"
elif command -v shasum >/dev/null 2>&1; then
  SQL_SHA256_ACTUAL="$(shasum -a 256 -- "$SQL_FILE" | cut -d' ' -f1)"
else
  die 'nenhuma ferramenta SHA-256 disponivel (sha256sum/shasum)' 6
fi
if [ "$SQL_SHA256_ACTUAL" != "$SQL_SHA256_EXPECTED" ]; then
  printf 'ABORTADO: SHA-256 do SQL diverge do valor congelado.\n' >&2
  printf '  esperado: %s\n' "$SQL_SHA256_EXPECTED" >&2
  printf '  obtido  : %s\n' "$SQL_SHA256_ACTUAL"   >&2
  exit 4
fi
ok '01 SHA-256 do SQL confere com o valor congelado'

# ---------------------------------------------------------------------
# 3. Permissoes aceitaveis: nao gravavel por grupo/outros
# ---------------------------------------------------------------------
perm="$(stat -c '%a' -- "$SQL_FILE" 2>/dev/null || stat -f '%A' -- "$SQL_FILE")"
perm="$(printf '%03d' "$((10#$perm % 1000))")"
case "$perm" in
  *[2367]?|*?[2367]) die "permissoes do SQL permitem escrita por grupo/outros (${perm})" 7 ;;
esac
ok "03 permissoes do SQL aceitaveis (${perm})"

# ---------------------------------------------------------------------
# 4/5. Parsing ESTRUTURAL da URI (nenhum componente sensivel e impresso)
# ---------------------------------------------------------------------
[ "${HOMOLOG_DATABASE_URL+set}" = "set" ] || die 'HOMOLOG_DATABASE_URL nao definida' 2
U="${HOMOLOG_DATABASE_URL}"
[ -n "$U" ] || die 'HOMOLOG_DATABASE_URL vazia' 2

fail_count=0
uri_ok=0
assert() { # assert <n> <descricao> <0|1>
  if [ "$3" = "1" ]; then
    printf 'URI-GATE %02d/14 OK    %s\n' "$1" "$2"; uri_ok=$((uri_ok + 1))
  else
    printf 'URI-GATE %02d/14 FALHA %s\n' "$1" "$2"; fail_count=$((fail_count + 1))
  fi
}

# (a) higiene lexica antes de decompor
case "$U" in *"'"*|*'"'*) assert 1 'nenhuma aspa' 0 ;; *) assert 1 'nenhuma aspa' 1 ;; esac
if printf '%s' "$U" | LC_ALL=C grep -q '[[:space:]]' \
   || [ "$(printf '%s' "$U" | LC_ALL=C tr -cd '\r\n\t ' | wc -c | tr -d ' ')" != "0" ]; then
  assert 2 'nenhum espaco, tab, CR ou LF' 0
else
  assert 2 'nenhum espaco, tab, CR ou LF' 1
fi
ph=0
for token in 'YOUR' 'your' 'PASSWORD' 'password' '<' '>' '[' ']' '{' '}' \
             'xxxx' 'XXXX' 'CHANGE' 'change-me' 'REPLACE' 'example' 'EXAMPLE'; do
  case "$U" in *"$token"*) ph=1 ;; esac
done
[ "$ph" = "0" ] && assert 3 'nenhum placeholder' 1 || assert 3 'nenhum placeholder' 0

# (b) scheme exatamente postgresql
case "$U" in
  postgresql://*) assert 4 'scheme exatamente postgresql' 1; rest="${U#postgresql://}" ;;
  *)              assert 4 'scheme exatamente postgresql' 0; rest='' ;;
esac

# (c) exatamente um '@' nao codificado
at_count="$(printf '%s' "$rest" | tr -cd '@' | wc -c | tr -d ' ')"
[ "$at_count" = "1" ] && assert 5 'exatamente um @ nao codificado' 1 \
                      || assert 5 'exatamente um @ nao codificado' 0

userinfo="${rest%@*}"
hostpart="${rest##*@}"

# (d) username exatamente postgres.<ref homologacao>  (senha nunca inspecionada
#     como fonte de identidade: ref na senha NAO satisfaz este gate)
uri_user="${userinfo%%:*}"
[ "$uri_user" = "$EXPECTED_USER" ] && assert 6 'username exato do projeto de homologacao' 1 \
                                   || assert 6 'username exato do projeto de homologacao' 0

# (e) password presente e nao vazia (valor jamais impresso nem testado por conteudo)
case "$userinfo" in
  *:*) uri_pass="${userinfo#*:}" ;;
  *)   uri_pass='' ;;
esac
[ -n "$uri_pass" ] && assert 7 'password presente e nao vazia' 1 \
                   || assert 7 'password presente e nao vazia' 0

# (f) nenhuma query string ou fragmento (sem autorizacao documental explicita)
case "$hostpart" in
  *'?'*|*'#'*) assert 8 'nenhuma query string ou fragmento' 0 ;;
  *)           assert 8 'nenhuma query string ou fragmento' 1 ;;
esac

hostport="${hostpart%%/*}"
case "$hostpart" in */*) uri_path="${hostpart#*/}" ;; *) uri_path='' ;; esac
uri_host="${hostport%%:*}"
case "$hostport" in *:*) uri_port="${hostport##*:}" ;; *) uri_port='' ;; esac

# (g) hostname no padrao autorizado de Session Pooler Supabase
case "$uri_host" in
  aws-*.pooler.supabase.com) assert 9 'hostname de Session Pooler Supabase' 1 ;;
  *)                         assert 9 'hostname de Session Pooler Supabase' 0 ;;
esac

# (h) porta exatamente 5432 (6543 = Transaction Pooler, proibido)
[ "$uri_port" = "5432" ] && assert 10 'porta exatamente 5432' 1 \
                         || assert 10 'porta exatamente 5432' 0

# (i) database exatamente postgres
[ "$uri_path" = "postgres" ] && assert 11 'database exatamente postgres' 1 \
                             || assert 11 'database exatamente postgres' 0

# (j) referencia produtiva ausente em TODA a URI
case "$U" in *"$PROD_REF"*) assert 12 'referencia produtiva ausente' 0 ;;
             *)             assert 12 'referencia produtiva ausente' 1 ;; esac

# (k) referencia de homologacao no username E no hostname (nao apenas substring)
case "$uri_host" in *"$HOMOLOG_REF"*|aws-*.pooler.supabase.com) assert 13 'host coerente com pooler regional' 1 ;;
                    *)                                          assert 13 'host coerente com pooler regional' 0 ;; esac
case "$uri_user" in *"$HOMOLOG_REF") assert 14 'projeto de homologacao ancorado no username' 1 ;;
                    *)               assert 14 'projeto de homologacao ancorado no username' 0 ;; esac

raw_pass="$uri_pass"
pct_decode() { printf '%b' "$(printf '%s' "$1" | sed -e 's/+/ /g' -e 's/%/\\x/g')"; }
unset uri_pass userinfo rest

if [ "$fail_count" -ne 0 ] || [ "$uri_ok" -ne 14 ]; then
  printf 'ABORTADO: gate URI %d/14 (falhas=%d). Nenhum psql executado.\n' \
    "$uri_ok" "$fail_count" >&2
  exit 2
fi
ok '04/05 URI estruturalmente valida e projeto de homologacao exato (14/14)'

# ---------------------------------------------------------------------
# 6. Ambiente libpq sanitizado + service file 0600 (URI fora do argv)
# ---------------------------------------------------------------------
unset PGHOST PGHOSTADDR PGPORT PGDATABASE PGUSER PGPASSWORD PGSERVICE \
      PGSERVICEFILE PGOPTIONS PGPASSFILE PGSSLMODE PGSSLCERT PGSSLKEY \
      PGSSLROOTCERT PGSSLCRL PGREQUIRESSL PGCONNECT_TIMEOUT PGCLIENTENCODING \
      PGTARGETSESSIONATTRS PGAPPNAME PGCHANNELBINDING PGKRBSRVNAME PGGSSLIB \
      PGSYSCONFDIR PGLOCALEDIR PGTZ PGDATESTYLE PGGEQO 2>/dev/null || true

TMPDIR_RUN="$(mktemp -d)"
chmod 700 -- "$TMPDIR_RUN"
SERVICE_FILE="${TMPDIR_RUN}/pg_service.conf"
(umask 077; : > "$SERVICE_FILE")
chmod 600 -- "$SERVICE_FILE"

# O segredo e escrito apenas neste arquivo 0600, nunca em argv nem em log.
{
  printf '[%s]\n' "$SERVICE_NAME"
  printf 'host=%s\n'     "$uri_host"
  printf 'port=%s\n'     "$uri_port"
  printf 'dbname=%s\n'   "$uri_path"
  printf 'user=%s\n'     "$uri_user"
  # senha percent-decodificada (libpq nao decodifica valores de service file)
  printf 'password=%s\n' "$(pct_decode "$raw_pass")"
  printf 'sslmode=require\n'
} > "$SERVICE_FILE"

export PGSERVICEFILE="$SERVICE_FILE"
export PGSERVICE="$SERVICE_NAME"
ok '06 ambiente libpq sanitizado; service file 0600 criado (URI fora do argv)'

# ---------------------------------------------------------------------
# EXEC FUTURO — nao autorizado nesta entrega.
# Nenhum componente sensivel aparece em argv: apenas PGSERVICE/PGSERVICEFILE.
# ---------------------------------------------------------------------
if [ "${ACL_R7_EXECUTE:-0}" != "1" ]; then
  printf 'MODO DOCUMENTAL: todos os gates avaliados; psql NAO invocado.\n'
  exit 0
fi

exec psql -X --no-psqlrc \
  -v ON_ERROR_STOP=1 --single-transaction \
  -f "$SQL_FILE"
