#!/usr/bin/env bash
# =====================================================================
# run-acl-remediation-r8.sh
# F1-ENV.1.4B-ACL-REMEDIATION-PLAN-R8
#
# NATUREZA: PROPOSTO. NAO EXECUTADO. NAO AUTORIZADO.
#
# ENTRYPOINT UNICO ADMITIDO para acl-remediation-r8.sql.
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
# SEGREDO: HOMOLOG_DATABASE_URL nunca e impressa, mascarada, registrada,
# interpolada em mensagem, colocada em argv, em PGPASSWORD ou em xtrace.
# O parsing/percent-decoding NAO e feito em shell: e delegado a Python 3
# (urllib.parse.urlsplit + urllib.parse.unquote, jamais unquote_plus), que
# recebe a URI por STDIN e grava diretamente o PGPASSFILE 0600. A senha
# decodificada nunca retorna ao shell.
#
# NOTA DE AUDITORIA: a autoverificacao do SHA-256 do SQL feita por este
# wrapper NAO substitui a conferencia externa do hash DESTE wrapper. A
# futura autorizacao devera congelar externamente ambos os digests.
# =====================================================================
set -Eeuo pipefail
IFS=$'\n\t'
set +x                      # nunca ecoar comandos (evita vazamento por xtrace)
umask 077

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
SQL_FILE="${SCRIPT_DIR}/acl-remediation-r8.sql"

# SHA-256 congelado de acl-remediation-r8.sql (registrado no relatorio R8).
SQL_SHA256_EXPECTED='7d1b27d486aeffa6605fde08cc022989d61486a0d7b195806a99b2047bbbff8a'

HOMOLOG_REF='fqqffqfsqjxiklizuqto'
PROD_REF='fipyeknmajdkihuowrpk'
EXPECTED_USER="postgres.${HOMOLOG_REF}"
EXPECTED_PORT='5432'
EXPECTED_DB='postgres'

TMPDIR_RUN=''

cleanup() {
  if [ -n "${TMPDIR_RUN:-}" ] && [ -d "${TMPDIR_RUN}" ]; then
    rm -rf -- "${TMPDIR_RUN}" || true
  fi
  TMPDIR_RUN=''
}
# Traps separados: EXIT limpa; INT/TERM encerram com codigo canonico e o
# proprio EXIT dispara o cleanup em seguida.
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

die() { printf 'ABORTADO: %s\n' "$1" >&2; exit "$2"; }
ok()  { printf 'GATE OK    %s\n' "$1"; }

# =====================================================================
# ORDEM NORMATIVA DE VALIDACAO (nada de psql antes de 1..6 completos)
#   1. integridade SHA-256 do SQL
#   2. existencia e tipo regular do arquivo
#   3. permissoes aceitaveis
#   4. URI estruturalmente valida (parser Python, 14 asserções)
#   5. projeto exato de homologacao
#   6. ambiente libpq sanitizado + PGPASSFILE 0600
# =====================================================================

# ---------------------------------------------------------------------
# 2'. Pre-requisito fisico do hash: arquivo existe e e regular
# ---------------------------------------------------------------------
[ -e "$SQL_FILE" ] || die "SQL ausente: ${SQL_FILE}" 3
if [ -L "$SQL_FILE" ]; then die "SQL e symlink: ${SQL_FILE}" 3; fi
[ -f "$SQL_FILE" ] || die "SQL nao e arquivo regular: ${SQL_FILE}" 3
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
# Pre-requisito do parser
# ---------------------------------------------------------------------
command -v python3 >/dev/null 2>&1 || die 'python3 indisponivel (parser de URI obrigatorio)' 8
[ "${HOMOLOG_DATABASE_URL+set}" = "set" ] || die 'HOMOLOG_DATABASE_URL nao definida' 2
[ -n "${HOMOLOG_DATABASE_URL}" ] || die 'HOMOLOG_DATABASE_URL vazia' 2

# ---------------------------------------------------------------------
# 6a. Sanitizacao do ambiente libpq herdado (antes de qualquer arquivo)
# ---------------------------------------------------------------------
unset PGHOST PGHOSTADDR PGPORT PGDATABASE PGUSER PGPASSWORD PGSERVICE \
      PGSERVICEFILE PGOPTIONS PGPASSFILE PGSSLMODE PGSSLCERT PGSSLKEY \
      PGSSLROOTCERT PGSSLCRL PGREQUIRESSL PGCONNECT_TIMEOUT PGCLIENTENCODING \
      PGTARGETSESSIONATTRS PGAPPNAME PGCHANNELBINDING PGKRBSRVNAME PGGSSLIB \
      PGSYSCONFDIR PGLOCALEDIR PGTZ PGDATESTYLE PGGEQO 2>/dev/null || true
ok '06a ambiente libpq herdado neutralizado'

TMPDIR_RUN="$(mktemp -d)"
chmod 700 -- "$TMPDIR_RUN"
PASSFILE="${TMPDIR_RUN}/pgpass"

# ---------------------------------------------------------------------
# 4/5. Parsing ESTRUTURAL da URI em Python 3 e gravacao do PGPASSFILE 0600.
#      A URI entra pelo AMBIENTE (nunca argv). A senha decodificada nunca volta
#      ao shell: o proprio parser escreve a linha libpq escapada no arquivo.
#      Saida do parser: apenas rotulos OK/FALHA e componentes NAO sensiveis.
# ---------------------------------------------------------------------
set +e
PARSE_OUT="$(
  python3 - "$PASSFILE" "$EXPECTED_USER" "$HOMOLOG_REF" "$PROD_REF" \
           "$EXPECTED_PORT" "$EXPECTED_DB" <<'PYEOF'
import fnmatch
import os
import re
import sys
from urllib.parse import urlsplit, unquote

passfile, expected_user, homolog_ref, prod_ref, expected_port, expected_db = sys.argv[1:7]
# A URI e lida do AMBIENTE (nunca de argv, nunca de stdin — stdin transporta
# o proprio programa) e nunca e impressa.
raw = os.environ["HOMOLOG_DATABASE_URL"]

ok_count = 0
fail_count = 0
TOTAL = 14


def assert_(n, label, cond):
    global ok_count, fail_count
    if cond:
        ok_count += 1
        print("URI-GATE %02d/%d OK    %s" % (n, TOTAL, label))
    else:
        fail_count += 1
        print("URI-GATE %02d/%d FALHA %s" % (n, TOTAL, label))


# --- 1. higiene lexica bruta ------------------------------------------------
assert_(1, "nenhuma aspa e nenhum espaco/CR/LF/TAB na URI bruta",
        not any(c in raw for c in "'\"") and not re.search(r"\s", raw))

PLACEHOLDERS = ("YOUR", "your", "PASSWORD", "password", "<", ">", "[", "]",
                "{", "}", "xxxx", "XXXX", "CHANGE", "change-me", "REPLACE",
                "example", "EXAMPLE")
assert_(2, "nenhum placeholder", not any(t in raw for t in PLACEHOLDERS))

# --- percent-encoding estruturalmente valido em TODA a URI ------------------
def pct_valid(s):
    i = 0
    while True:
        i = s.find("%", i)
        if i == -1:
            return True
        if not re.match(r"%[0-9A-Fa-f]{2}", s[i:i + 3]):
            return False
        i += 3


assert_(3, "percent-encoding sintaticamente valido", pct_valid(raw))

# --- parsing estrutural -----------------------------------------------------
try:
    u = urlsplit(raw)
except ValueError:
    u = None
assert_(4, "URI decomponivel por urlsplit", u is not None)
if u is None:
    print("PARSER FALHA: URI nao decomponivel")
    sys.exit(2)

assert_(5, "scheme exatamente postgresql", u.scheme == "postgresql")

# username / password: unquote (NUNCA unquote_plus -> '+' permanece '+')
try:
    user = unquote(u.username or "", errors="strict")
except Exception:
    user = None
try:
    pwd = unquote(u.password, errors="strict") if u.password is not None else None
except Exception:
    pwd = None

assert_(6, "username exato do projeto de homologacao", user == expected_user)
assert_(7, "password presente e nao vazia", isinstance(pwd, str) and pwd != "")

host = (u.hostname or "")
assert_(8, "hostname de Session Pooler Supabase autorizado",
        fnmatch.fnmatchcase(host, "aws-*.pooler.supabase.com"))

# exatamente um host: netloc pos-'@' sem virgulas e com no maximo um ':'
netloc_host = u.netloc.rsplit("@", 1)[-1]
assert_(9, "exatamente um host declarado",
        u.netloc.count("@") == 1 and "," not in netloc_host
        and netloc_host.count(":") == 1 and not netloc_host.startswith("["))

try:
    port = u.port
except ValueError:
    port = None
assert_(10, "porta exatamente %s" % expected_port, port == int(expected_port))
assert_(11, "path exatamente /%s, query vazia, fragment vazio" % expected_db,
        u.path == "/" + expected_db and u.query == "" and u.fragment == "")

assert_(12, "referencia produtiva ausente em toda a URI", prod_ref not in raw)
assert_(13, "projeto de homologacao ancorado no username",
        isinstance(user, str) and user.endswith("." + homolog_ref))

# --- caracteres proibidos APOS o percent-decoding ---------------------------
def clean(s):
    if not isinstance(s, str):
        return False
    if "\x00" in s or "\r" in s or "\n" in s or "\t" in s:
        return False
    return not any(ord(c) < 0x20 or ord(c) == 0x7F for c in s)


assert_(14, "componentes decodificados sem NUL/CR/LF/TAB/controle",
        clean(user) and clean(pwd) and clean(host))

if fail_count != 0 or ok_count != TOTAL:
    print("PARSER FALHA: %d/%d gates" % (ok_count, TOTAL))
    sys.exit(2)

# --- gravacao do PGPASSFILE 0600 (formato libpq, escapes \\ e \:) -----------
def esc(v):
    return v.replace("\\", "\\\\").replace(":", "\\:")


line = ":".join([esc(host), esc(str(port)), esc(expected_db),
                 esc(user), esc(pwd)]) + "\n"

fd = os.open(passfile, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
with os.fdopen(fd, "w") as fh:
    fh.write(line)
os.chmod(passfile, 0o600)

# Saida NAO sensivel consumida pelo shell (a senha jamais e impressa).
print("PARSER OK 14/14")
print("HOST=%s" % host)
print("PORT=%d" % port)
PYEOF
)"
PARSE_RC=$?
set -e

printf '%s\n' "$PARSE_OUT" | grep -v '^HOST=\|^PORT=' || true

if [ "$PARSE_RC" -ne 0 ]; then
  printf 'ABORTADO: gate estrutural da URI reprovado. Nenhum psql executado.\n' >&2
  exit 2
fi

URI_HOST="$(printf '%s\n' "$PARSE_OUT" | sed -n 's/^HOST=//p')"
URI_PORT="$(printf '%s\n' "$PARSE_OUT" | sed -n 's/^PORT=//p')"
[ -n "$URI_HOST" ] || die 'host validado ausente na saida do parser' 2
[ "$URI_PORT" = "$EXPECTED_PORT" ] || die 'porta validada divergente' 2
[ -f "$PASSFILE" ] || die 'PGPASSFILE nao foi criado pelo parser' 5
pfperm="$(stat -c '%a' -- "$PASSFILE" 2>/dev/null || stat -f '%A' -- "$PASSFILE")"
[ "$pfperm" = "600" ] || die "PGPASSFILE com permissoes inesperadas (${pfperm})" 7
ok '04/05 URI estruturalmente valida e projeto de homologacao exato (14/14)'

# ---------------------------------------------------------------------
# 6b. Ambiente de conexao reconstruido do zero (sem senha em variavel)
# ---------------------------------------------------------------------
export PGHOST="$URI_HOST"
export PGPORT="$EXPECTED_PORT"
export PGDATABASE="$EXPECTED_DB"
export PGUSER="$EXPECTED_USER"
export PGPASSFILE="$PASSFILE"
export PGSSLMODE='require'
ok '06b PGHOST/PGPORT/PGDATABASE/PGUSER/PGPASSFILE/PGSSLMODE definidos (0600)'

# ---------------------------------------------------------------------
# EXEC FUTURO — nao autorizado nesta entrega.
# Sem 'exec': psql roda como PROCESSO FILHO, o rc e preservado, o cleanup
# ocorre em qualquer desfecho e o trap EXIT e removido antes do exit final.
# ---------------------------------------------------------------------
if [ "${ACL_R8_EXECUTE:-0}" != "1" ]; then
  printf 'MODO DOCUMENTAL: todos os gates avaliados; psql NAO invocado.\n'
  cleanup
  trap - EXIT
  exit 0
fi

PSQL_BIN="${PSQL_BIN:-psql}"
PSQL_PID=''
rc=0

# Durante a execucao do filho, INT/TERM propagam o sinal ao psql, limpam o
# diretorio temporario e saem com o codigo canonico (130/143). Fora dessa
# janela valem os traps de topo.
on_signal() { # on_signal <SIGNAL> <exit-code>
  if [ -n "$PSQL_PID" ]; then kill -"$1" "$PSQL_PID" 2>/dev/null || true; wait "$PSQL_PID" 2>/dev/null || true; fi
  cleanup
  trap - EXIT
  exit "$2"
}
trap 'on_signal INT 130'  INT
trap 'on_signal TERM 143' TERM

"$PSQL_BIN" -X --no-psqlrc \
  -v ON_ERROR_STOP=1 --single-transaction \
  -f "$SQL_FILE" &
PSQL_PID=$!
wait "$PSQL_PID" || rc=$?
PSQL_PID=''

trap 'exit 130' INT
trap 'exit 143' TERM
cleanup
trap - EXIT
exit "$rc"
