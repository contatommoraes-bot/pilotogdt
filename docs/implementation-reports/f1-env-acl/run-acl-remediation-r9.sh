#!/usr/bin/env bash
# =====================================================================
# run-acl-remediation-r9.sh
# F1-ENV.1.4B-ACL-REMEDIATION-PLAN-R9
#
# NATUREZA: PROPOSTO. NAO AUTORIZADO PARA EXECUCAO REAL.
#
# ENTRYPOINT UNICO ADMITIDO para acl-remediation-r9.sql.
# O SQL isolado nao e um procedimento autorizado: sem --single-transaction
# poderia operar em AUTOCOMMIT e persistir mutacoes parciais.
#
# SEGURANCA:
#   * pareamento SHA-256 do SQL antes de qualquer conexao;
#   * parser Python urlsplit/unquote (nunca unquote_plus);
#   * PGPASSFILE temporario 0600; senha fora de argv/PGPASSWORD/log/xtrace;
#   * HOMOLOG_DATABASE_URL removida antes de qualquer processo filho;
#   * ambiente do filho criado por env -i;
#   * modo real resolve psql internamente e rejeita PSQL_BIN externo;
#   * modo de teste e mutuamente exclusivo e usa mock interno fixo, sem rede.
# =====================================================================
set -Eeuo pipefail
IFS=$'\n\t'
set +x
umask 077

# PATH controlado para impedir resolucao por diretorios arbitrarios do chamador.
SAFE_PATH='/usr/local/bin:/usr/bin:/bin:/opt/homebrew/bin:/usr/local/pgsql/bin'
PATH="$SAFE_PATH"
export PATH
hash -r 2>/dev/null || true

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
SQL_FILE="${SCRIPT_DIR}/acl-remediation-r9.sql"
SQL_SHA256_EXPECTED='5ac79d339baa2127b07d986e74fad27439e3d2befba7bca72d5dd8f9f0fd7ec8'

HOMOLOG_REF='fqqffqfsqjxiklizuqto'
PROD_REF='fipyeknmajdkihuowrpk'
EXPECTED_USER="postgres.${HOMOLOG_REF}"
EXPECTED_PORT='5432'
EXPECTED_DB='postgres'

EXEC_MODE="${ACL_R9_EXECUTE:-0}"
TEST_MODE="${ACL_R9_TEST_MODE:-0}"
TMPDIR_RUN=''
PASSFILE=''

cleanup() {
  if [ -n "${TMPDIR_RUN:-}" ] && [ -d "$TMPDIR_RUN" ]; then
    rm -rf -- "$TMPDIR_RUN" || true
  fi
  TMPDIR_RUN=''
  PASSFILE=''
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

die() { printf 'ABORTADO: %s\n' "$1" >&2; exit "$2"; }
ok()  { printf 'GATE OK    %s\n' "$1"; }

case "$EXEC_MODE" in 0|1) ;; *) die 'ACL_R9_EXECUTE deve ser 0 ou 1' 9 ;; esac
case "$TEST_MODE" in 0|1) ;; *) die 'ACL_R9_TEST_MODE deve ser 0 ou 1' 9 ;; esac
[ ! "$EXEC_MODE" = '1' ] || [ ! "$TEST_MODE" = '1' ] \
  || die 'ACL_R9_EXECUTE=1 e ACL_R9_TEST_MODE=1 sao mutuamente exclusivos' 9

# Qualquer tentativa de substituir o binario real e recusada em todos os modos.
[ "${PSQL_BIN+set}" != 'set' ] || die 'PSQL_BIN externo e proibido' 9
[ "${ACL_R9_TEST_MOCK+set}" != 'set' ] || die 'mock externo e proibido; teste usa mock interno fixo' 9

# Controles de teste nao podem contaminar modo documental/real.
if [ "$TEST_MODE" != '1' ]; then
  for v in ACL_R9_TEST_RC ACL_R9_TEST_HOLD ACL_R9_TEST_EXPECT_SUFFIX_B64; do
    [ "${!v+set}" != 'set' ] || die "$v so e permitido com ACL_R9_TEST_MODE=1" 9
  done
fi

# ---------------------------------------------------------------------
# 1/2. Arquivo SQL e integridade criptografica
# ---------------------------------------------------------------------
[ -e "$SQL_FILE" ] || die "SQL ausente: ${SQL_FILE}" 3
[ ! -L "$SQL_FILE" ] || die "SQL e symlink: ${SQL_FILE}" 3
[ -f "$SQL_FILE" ] || die "SQL nao e arquivo regular: ${SQL_FILE}" 3
[ -r "$SQL_FILE" ] || die "SQL nao legivel: ${SQL_FILE}" 3
ok '02 SQL existente, regular, nao-symlink e legivel'

if command -v sha256sum >/dev/null 2>&1; then
  SQL_SHA256_ACTUAL="$(sha256sum -- "$SQL_FILE" | cut -d' ' -f1)"
elif command -v shasum >/dev/null 2>&1; then
  SQL_SHA256_ACTUAL="$(shasum -a 256 -- "$SQL_FILE" | cut -d' ' -f1)"
else
  die 'nenhuma ferramenta SHA-256 disponivel' 6
fi
[ "$SQL_SHA256_ACTUAL" = "$SQL_SHA256_EXPECTED" ] \
  || die 'SHA-256 do SQL diverge do valor congelado' 4
ok '01 SHA-256 do SQL confere'

perm="$(stat -c '%a' -- "$SQL_FILE" 2>/dev/null || stat -f '%A' -- "$SQL_FILE")"
perm="$(printf '%03d' "$((10#$perm % 1000))")"
case "$perm" in *[2367]?|*?[2367]) die "SQL gravavel por grupo/outros (${perm})" 7 ;; esac
ok "03 permissoes do SQL aceitaveis (${perm})"

# ---------------------------------------------------------------------
# 3/4/5. URI e projeto exato
# ---------------------------------------------------------------------
command -v python3 >/dev/null 2>&1 || die 'python3 indisponivel' 8
[ "${HOMOLOG_DATABASE_URL+set}" = 'set' ] || die 'HOMOLOG_DATABASE_URL nao definida' 2
[ -n "$HOMOLOG_DATABASE_URL" ] || die 'HOMOLOG_DATABASE_URL vazia' 2
# O parser recebe a URI exclusivamente pelo ambiente; a variavel sera removida
# imediatamente apos o PGPASSFILE ser validado e antes de qualquer filho.
export HOMOLOG_DATABASE_URL

# Neutraliza integralmente configuracoes libpq herdadas antes de criar artefatos.
unset PGHOST PGHOSTADDR PGPORT PGDATABASE PGUSER PGPASSWORD PGSERVICE \
      PGSERVICEFILE PGOPTIONS PGPASSFILE PGSSLMODE PGSSLCERT PGSSLKEY \
      PGSSLROOTCERT PGSSLCRL PGREQUIRESSL PGCONNECT_TIMEOUT PGCLIENTENCODING \
      PGTARGETSESSIONATTRS PGAPPNAME PGCHANNELBINDING PGKRBSRVNAME PGGSSLIB \
      PGSYSCONFDIR PGLOCALEDIR PGTZ PGDATESTYLE PGGEQO 2>/dev/null || true
ok '06a ambiente libpq herdado neutralizado'

TMP_BASE="${TMPDIR:-/tmp}"
TMPDIR_RUN="$(mktemp -d "${TMP_BASE%/}/acl-r9.XXXXXX")"
chmod 700 -- "$TMPDIR_RUN"
PASSFILE="${TMPDIR_RUN}/pgpass"

set +e
PARSE_OUT="$(
  python3 - "$PASSFILE" "$EXPECTED_USER" "$HOMOLOG_REF" "$PROD_REF" \
           "$EXPECTED_PORT" "$EXPECTED_DB" <<'PYEOF'
import os
import re
import sys
import unicodedata
from urllib.parse import unquote, urlsplit

passfile, expected_user, homolog_ref, prod_ref, expected_port, expected_db = sys.argv[1:7]
raw = os.environ["HOMOLOG_DATABASE_URL"]

ok_count = 0
fail_count = 0
TOTAL = 14


def assert_(n, label, cond):
    global ok_count, fail_count
    if cond:
        ok_count += 1
        print(f"URI-GATE {n:02d}/{TOTAL} OK    {label}")
    else:
        fail_count += 1
        print(f"URI-GATE {n:02d}/{TOTAL} FALHA {label}")


def pct_valid(value):
    i = 0
    while True:
        i = value.find("%", i)
        if i == -1:
            return True
        if not re.fullmatch(r"%[0-9A-Fa-f]{2}", value[i:i + 3]):
            return False
        i += 3


def clean(value):
    if not isinstance(value, str):
        return False
    for char in value:
        category = unicodedata.category(char)
        if category == "Cc" or category in {"Zl", "Zp"}:
            return False
    return True


assert_(1, "URI bruta sem aspas ou whitespace",
        not any(c in raw for c in "'\"") and not re.search(r"\s", raw))
placeholders = ("YOUR", "your", "PASSWORD", "password", "<", ">", "[", "]",
                "{", "}", "xxxx", "XXXX", "CHANGE", "change-me", "REPLACE",
                "example", "EXAMPLE")
assert_(2, "nenhum placeholder", not any(token in raw for token in placeholders))
assert_(3, "percent-encoding sintaticamente valido", pct_valid(raw))

try:
    uri = urlsplit(raw)
except (ValueError, UnicodeError):
    uri = None
assert_(4, "URI decomponivel por urlsplit", uri is not None)
if uri is None:
    sys.exit(2)

assert_(5, "scheme exatamente postgresql", uri.scheme == "postgresql")

try:
    raw_user = uri.username or ""
    user = unquote(raw_user, errors="strict")
except (UnicodeDecodeError, ValueError):
    raw_user = ""
    user = None
try:
    password = unquote(uri.password, errors="strict") if uri.password is not None else None
except (UnicodeDecodeError, ValueError):
    password = None

# Identidade nao aceita codificacao alternativa: bruto e decodificado devem ser exatos.
assert_(6, "username bruto e decodificado exatamente do projeto de homologacao",
        raw_user == expected_user and user == expected_user)
assert_(7, "password presente e nao vazia", isinstance(password, str) and password != "")

host = uri.hostname or ""
host_ok = re.fullmatch(r"aws-[a-z0-9-]+\.pooler\.supabase\.com", host) is not None
assert_(8, "hostname autorizado de Session Pooler Supabase", host_ok)

netloc_host = uri.netloc.rsplit("@", 1)[-1]
assert_(9, "exatamente um host declarado",
        uri.netloc.count("@") == 1 and "," not in netloc_host
        and netloc_host.count(":") == 1 and not netloc_host.startswith("[")
        and "%" not in netloc_host)

try:
    port = uri.port
except ValueError:
    port = None
assert_(10, f"porta exatamente {expected_port}", port == int(expected_port))
assert_(11, f"path /{expected_db}; query e fragment vazios",
        uri.path == "/" + expected_db and uri.query == "" and uri.fragment == "")
assert_(12, "referencia produtiva ausente em toda a URI", prod_ref not in raw)
assert_(13, "projeto ancorado no username", user == "postgres." + homolog_ref)
assert_(14, "componentes decodificados sem Cc/Zl/Zp",
        clean(user) and clean(password) and clean(host))

if fail_count != 0 or ok_count != TOTAL:
    print(f"PARSER FALHA: {ok_count}/{TOTAL} gates")
    sys.exit(2)


def escape_pgpass(value):
    return value.replace("\\", "\\\\").replace(":", "\\:")

line = ":".join([
    escape_pgpass(host),
    escape_pgpass(str(port)),
    escape_pgpass(expected_db),
    escape_pgpass(user),
    escape_pgpass(password),
]) + "\n"

fd = os.open(passfile, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
with os.fdopen(fd, "w", encoding="utf-8", newline="") as handle:
    handle.write(line)
os.chmod(passfile, 0o600)

print("PARSER OK 14/14")
print(f"HOST={host}")
print(f"PORT={port}")
PYEOF
)"
PARSE_RC=$?
set -e

printf '%s\n' "$PARSE_OUT" | grep -v '^HOST=\|^PORT=' || true
[ "$PARSE_RC" -eq 0 ] || die 'gate estrutural da URI reprovado; nenhum filho executado' 2

URI_HOST="$(printf '%s\n' "$PARSE_OUT" | sed -n 's/^HOST=//p')"
URI_PORT="$(printf '%s\n' "$PARSE_OUT" | sed -n 's/^PORT=//p')"
[ -n "$URI_HOST" ] || die 'host validado ausente' 2
[ "$URI_PORT" = "$EXPECTED_PORT" ] || die 'porta validada divergente' 2
[ -f "$PASSFILE" ] && [ ! -L "$PASSFILE" ] || die 'PGPASSFILE ausente ou irregular' 5
pfperm="$(stat -c '%a' -- "$PASSFILE" 2>/dev/null || stat -f '%A' -- "$PASSFILE")"
[ "$pfperm" = '600' ] || die "PGPASSFILE com permissoes inesperadas (${pfperm})" 7
ok '04/05 URI valida, projeto exato e PGPASSFILE 0600'

# A URI deixa de existir antes de qualquer processo filho.
unset HOMOLOG_DATABASE_URL
[ "${HOMOLOG_DATABASE_URL+set}" != 'set' ] || die 'HOMOLOG_DATABASE_URL permaneceu no ambiente' 9
ok '06b HOMOLOG_DATABASE_URL removida antes do filho'

# ---------------------------------------------------------------------
# Ambiente minimo do filho (env -i): seis parametros libpq autorizados.
# HOME temporario impede leitura de credenciais/configuracoes do usuario.
# ---------------------------------------------------------------------
CHILD_ENV=(
  "HOME=$TMPDIR_RUN"
  'LC_ALL=C'
  "PATH=$SAFE_PATH"
  "PGHOST=$URI_HOST"
  "PGPORT=$EXPECTED_PORT"
  "PGDATABASE=$EXPECTED_DB"
  "PGUSER=$EXPECTED_USER"
  "PGPASSFILE=$PASSFILE"
  'PGSSLMODE=require'
)

# ---------------------------------------------------------------------
# MODO DOCUMENTAL: valida tudo, mas nao cria processo filho.
# ---------------------------------------------------------------------
if [ "$EXEC_MODE" != '1' ] && [ "$TEST_MODE" != '1' ]; then
  printf 'MODO DOCUMENTAL: gates concluidos; nenhum processo filho ou conexao.\n'
  cleanup
  trap - EXIT
  exit 0
fi

# ---------------------------------------------------------------------
# MODO DE TESTE: mock interno fixo, criado pelo proprio wrapper.
# Nao aceita caminho externo e nao contem operacoes de rede.
# ---------------------------------------------------------------------
if [ "$TEST_MODE" = '1' ]; then
  TEST_RC="${ACL_R9_TEST_RC:-0}"
  TEST_HOLD="${ACL_R9_TEST_HOLD:-0}"
  TEST_EXPECT_SUFFIX_B64="${ACL_R9_TEST_EXPECT_SUFFIX_B64:-}"
  case "$TEST_RC" in ''|*[!0-9]*) die 'ACL_R9_TEST_RC invalido' 9 ;; esac
  [ "$TEST_RC" -ge 0 ] && [ "$TEST_RC" -le 255 ] || die 'ACL_R9_TEST_RC fora de 0..255' 9
  case "$TEST_HOLD" in 0|1) ;; *) die 'ACL_R9_TEST_HOLD deve ser 0 ou 1' 9 ;; esac

  MOCK_BIN="${TMPDIR_RUN}/mock-psql-r9"
  cat > "$MOCK_BIN" <<'MOCKEOF'
#!/usr/bin/env bash
set -Eeuo pipefail
[ "${HOMOLOG_DATABASE_URL+set}" != 'set' ] || exit 91

allowed=' PGHOST PGPORT PGDATABASE PGUSER PGPASSFILE PGSSLMODE '
while IFS='=' read -r name _; do
  case "$name" in
    PG*) case "$allowed" in *" $name "*) ;; *) exit 92 ;; esac ;;
  esac
done < <(env)

[ -f "$PGPASSFILE" ] && [ ! -L "$PGPASSFILE" ] || exit 93
perm="$(stat -c '%a' -- "$PGPASSFILE" 2>/dev/null || stat -f '%A' -- "$PGPASSFILE")"
[ "$perm" = '600' ] || exit 94

if [ -n "${ACL_R9_TEST_EXPECT_SUFFIX_B64:-}" ]; then
  python3 - "$PGPASSFILE" "$ACL_R9_TEST_EXPECT_SUFFIX_B64" <<'PYMOCK'
import base64, pathlib, sys
actual = pathlib.Path(sys.argv[1]).read_bytes()
expected = base64.b64decode(sys.argv[2], validate=True)
if not actual.endswith(expected):
    raise SystemExit(95)
PYMOCK
fi

if [ "${ACL_R9_TEST_HOLD:-0}" = '1' ]; then
  trap 'exit 130' INT
  trap 'exit 143' TERM
  while :; do read -r -t 1 _ || true; done
fi
exit "${ACL_R9_TEST_RC:-0}"
MOCKEOF
  chmod 700 -- "$MOCK_BIN"

  # Acrescenta somente controles sinteticos de teste ao ambiente isolado.
  TEST_ENV=(
    "ACL_R9_TEST_RC=$TEST_RC"
    "ACL_R9_TEST_HOLD=$TEST_HOLD"
    "ACL_R9_TEST_EXPECT_SUFFIX_B64=$TEST_EXPECT_SUFFIX_B64"
  )
  CHILD_CMD=(env -i "${CHILD_ENV[@]}" "${TEST_ENV[@]}" "$MOCK_BIN"
    -X --no-psqlrc -v ON_ERROR_STOP=1 --single-transaction -f "$SQL_FILE")
  CHILD_LABEL='mock interno R9'
else
  # -------------------------------------------------------------------
  # MODO REAL FUTURO: psql resolvido internamente em PATH controlado.
  # -------------------------------------------------------------------
  [ "$(type -t psql 2>/dev/null || true)" = 'file' ] || die 'psql real nao resolvido como arquivo' 10
  PSQL_PATH="$(command -v psql)"
  case "$PSQL_PATH" in /*) ;; *) die 'caminho de psql nao absoluto' 10 ;; esac
  if command -v readlink >/dev/null 2>&1 && readlink -f "$PSQL_PATH" >/dev/null 2>&1; then
    PSQL_PATH="$(readlink -f "$PSQL_PATH")"
  else
    PSQL_PATH="$(python3 -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$PSQL_PATH")"
  fi
  [ -f "$PSQL_PATH" ] && [ -x "$PSQL_PATH" ] || die 'psql resolvido nao e arquivo executavel' 10
  pperm="$(stat -c '%a' -- "$PSQL_PATH" 2>/dev/null || stat -f '%A' -- "$PSQL_PATH")"
  pperm="$(printf '%03d' "$((10#$pperm % 1000))")"
  case "$pperm" in *[2367]?|*?[2367]) die "psql gravavel por grupo/outros (${pperm})" 10 ;; esac

  CHILD_CMD=(env -i "${CHILD_ENV[@]}" "$PSQL_PATH"
    -X --no-psqlrc -v ON_ERROR_STOP=1 --single-transaction -f "$SQL_FILE")
  CHILD_LABEL='psql real'
fi

rc=0
# O filho permanece em primeiro plano e no mesmo process group. Assim sinais
# de terminal atingem diretamente o filho; os traps do wrapper garantem cleanup
# e codigos canonicos quando o shell tambem recebe INT/TERM.
trap 'cleanup; trap - EXIT; exit 130' INT
trap 'cleanup; trap - EXIT; exit 143' TERM
set +e
"${CHILD_CMD[@]}"
rc=$?
set -e
cleanup
trap - EXIT
printf 'FILHO CONCLUIDO: %s | rc=%d\n' "$CHILD_LABEL" "$rc"
exit "$rc"
