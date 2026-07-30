#!/usr/bin/env bash
set -Eeuo pipefail
IFS=$'\n\t'
set +x
umask 077

SAFE_PATH='/usr/local/bin:/usr/bin:/bin'
PATH="$SAFE_PATH"
export PATH
hash -r 2>/dev/null || true

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
SQL_FILE="${SCRIPT_DIR}/migration-metadata-readonly.sql"
SQL_SHA256_EXPECTED='1db818ec9b58ff92683d9be4401ea0b71868fbefb7c64e937a27dd1afb49d880'
HOMOLOG_REF='fqqffqfsqjxiklizuqto'
PROD_REF='fipyeknmajdkihuowrpk'
EXPECTED_USER="postgres.${HOMOLOG_REF}"
EXPECTED_PORT='5432'
EXPECTED_DB='postgres'

TMPDIR_RUN=''
PASSFILE=''
cleanup() {
  if [ -n "${TMPDIR_RUN:-}" ] && [ -d "$TMPDIR_RUN" ]; then
    rm -rf -- "$TMPDIR_RUN" || true
  fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

die() { printf 'ABORTADO: %s\n' "$1" >&2; exit "$2"; }
ok() { printf 'GATE OK    %s\n' "$1"; }

[ -e "$SQL_FILE" ] || die 'SQL fixo ausente' 3
[ ! -L "$SQL_FILE" ] || die 'SQL fixo e symlink' 3
[ -f "$SQL_FILE" ] || die 'SQL fixo nao e arquivo regular' 3
[ -r "$SQL_FILE" ] || die 'SQL fixo nao e legivel' 3
[ "$(LC_ALL=C tr -cd '\r' < "$SQL_FILE" | wc -c | tr -d ' ')" = '0' ] \
  || die 'SQL fixo contem CR; somente LF canonico e aceito' 4

SQL_SHA256_ACTUAL="$(sha256sum -- "$SQL_FILE" | cut -d' ' -f1)"
[ "$SQL_SHA256_ACTUAL" = "$SQL_SHA256_EXPECTED" ] \
  || die 'SHA-256 do SQL fixo diverge do valor congelado' 4
ok 'integridade do SQL fixo confirmada'

# Defesa complementar ao hash: nenhum metacomando, substituicao psql ou canal SQL alternativo.
if LC_ALL=C grep -nE '^[[:space:]]*\\' -- "$SQL_FILE" >/dev/null; then
  die 'metacomando psql proibido no SQL fixo' 5
fi
if LC_ALL=C grep -nE "(^|[^:]):([[:alpha:]_][[:alnum:]_]*|'[^']+'|\"[^\"]+\")" -- "$SQL_FILE" >/dev/null; then
  die 'substituicao de variavel psql proibida no SQL fixo' 5
fi

command -v python3 >/dev/null 2>&1 || die 'python3 indisponivel' 8
[ "${HOMOLOG_DATABASE_URL+set}" = 'set' ] || die 'HOMOLOG_DATABASE_URL nao definida' 2
[ -n "$HOMOLOG_DATABASE_URL" ] || die 'HOMOLOG_DATABASE_URL vazia' 2
export HOMOLOG_DATABASE_URL

unset PGHOST PGHOSTADDR PGPORT PGDATABASE PGUSER PGPASSWORD PGSERVICE \
  PGSERVICEFILE PGOPTIONS PGPASSFILE PGSSLMODE PGSSLCERT PGSSLKEY \
  PGSSLROOTCERT PGSSLCRL PGREQUIRESSL PGCONNECT_TIMEOUT PGCLIENTENCODING \
  PGTARGETSESSIONATTRS PGAPPNAME PGCHANNELBINDING PGKRBSRVNAME PGGSSLIB \
  PGSYSCONFDIR PGLOCALEDIR PGTZ PGDATESTYLE PGGEQO 2>/dev/null || true

TMP_BASE="${TMPDIR:-/tmp}"
TMPDIR_RUN="$(mktemp -d "${TMP_BASE%/}/migration-metadata-readonly.XXXXXX")"
chmod 700 -- "$TMPDIR_RUN"
PASSFILE="${TMPDIR_RUN}/pgpass"
ENV_FILE="${TMPDIR_RUN}/child-env.json"
STDOUT_RAW="${TMPDIR_RUN}/stdout.raw"
STDERR_RAW="${TMPDIR_RUN}/stderr.raw"
SANITIZED="${TMPDIR_RUN}/sanitized.out"
REDACTION_FILE="${TMPDIR_RUN}/redaction.json"

set +e
PARSE_OUT="$(python3 - "$PASSFILE" "$ENV_FILE" "$REDACTION_FILE" \
  "$EXPECTED_USER" "$HOMOLOG_REF" "$PROD_REF" "$EXPECTED_PORT" "$EXPECTED_DB" <<'PYEOF'
import json
import os
import re
import sys
import unicodedata
from urllib.parse import unquote, urlsplit

passfile, envfile, redaction_file, expected_user, homolog_ref, prod_ref, expected_port, expected_db = sys.argv[1:9]
raw = os.environ['HOMOLOG_DATABASE_URL']
checks = []
def gate(label, condition):
    checks.append(bool(condition))
    print(f"URI-GATE {len(checks):02d}/14 {'OK' if condition else 'FALHA'} {label}")
def pct_valid(value):
    return re.search(r'%(?![0-9A-Fa-f]{2})', value) is None
def clean(value):
    return isinstance(value, str) and all(
        unicodedata.category(ch) != 'Cc' and unicodedata.category(ch) not in {'Zl', 'Zp'}
        for ch in value
    )
def required_component(value):
    return isinstance(value, str) and value != '' and not any(ch in value for ch in ('\x00', '\r', '\n'))

gate('URI bruta sem aspas ou whitespace', not any(c in raw for c in "'\"") and not re.search(r'\s', raw))
placeholders = ('YOUR', 'your', 'PASSWORD', 'password', '<', '>', '[', ']', '{', '}', 'xxxx', 'XXXX', 'CHANGE', 'change-me', 'REPLACE', 'example', 'EXAMPLE')
gate('nenhum placeholder', not any(token in raw for token in placeholders))
gate('percent-encoding sintaticamente valido', pct_valid(raw))
try:
    uri = urlsplit(raw)
except (ValueError, UnicodeError):
    uri = None
gate('URI decomponivel por urlsplit', uri is not None)
if uri is None:
    raise SystemExit(2)
gate('scheme exatamente postgresql', uri.scheme == 'postgresql')
try:
    raw_user = uri.username or ''
    user = unquote(raw_user, errors='strict')
    password = unquote(uri.password, errors='strict') if uri.password is not None else None
except (UnicodeDecodeError, ValueError):
    raw_user, user, password = '', None, None
gate('username bruto e decodificado exatamente de homologacao', raw_user == expected_user and user == expected_user)
gate('password presente e nao vazia', required_component(password))
host = uri.hostname or ''
gate('hostname autorizado de Session Pooler Supabase', re.fullmatch(r'aws-[a-z0-9-]+\.pooler\.supabase\.com', host) is not None)
netloc_host = uri.netloc.rsplit('@', 1)[-1]
gate('exatamente um host declarado', uri.netloc.count('@') == 1 and ',' not in netloc_host and netloc_host.count(':') == 1 and not netloc_host.startswith('[') and '%' not in netloc_host)
try:
    port = uri.port
except ValueError:
    port = None
gate('porta exatamente 5432', port == int(expected_port))
gate('path /postgres; query e fragment vazios', uri.path == '/' + expected_db and uri.query == '' and uri.fragment == '')
gate('referencia produtiva ausente em toda a URI', prod_ref not in raw)
gate('projeto ancorado no username', user == 'postgres.' + homolog_ref)
gate('componentes decodificados validos', clean(user) and clean(password) and clean(host) and all(required_component(v) for v in (host, user, expected_db, str(port))))
if len(checks) != 14 or not all(checks):
    raise SystemExit(2)

def pgpass_escape(value):
    return value.replace('\\', '\\\\').replace(':', '\\:')
line = ':'.join(pgpass_escape(v) for v in (host, str(port), expected_db, user, password)) + '\n'
if line.count('\n') != 1 or not line.endswith('\n'):
    raise SystemExit(15)
fd = os.open(passfile, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
with os.fdopen(fd, 'w', encoding='utf-8', newline='') as handle:
    handle.write(line)
os.chmod(passfile, 0o600)
child_env = {
    'HOME': os.path.dirname(passfile), 'LC_ALL': 'C.UTF-8', 'PATH': '/usr/local/bin:/usr/bin:/bin',
    'PGHOST': host, 'PGPORT': expected_port, 'PGDATABASE': expected_db, 'PGUSER': user,
    'PGPASSFILE': passfile, 'PGSSLMODE': 'require', 'PGOPTIONS': '-c default_transaction_read_only=on',
    'PGCONNECT_TIMEOUT': '15'
}
for path, payload in ((envfile, child_env), (redaction_file, {'host': host, 'user': user, 'password': password, 'uri': raw})):
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(fd, 'w', encoding='utf-8', newline='') as handle:
        json.dump(payload, handle, ensure_ascii=False, separators=(',', ':'))
        handle.write('\n')
    os.chmod(path, 0o600)
print('PARSER OK 14/14')
PYEOF
)"
PARSE_RC=$?
set -e
printf '%s\n' "$PARSE_OUT"
[ "$PARSE_RC" -eq 0 ] || die 'gate estrutural da URI reprovado; nenhum filho executado' 2

for protected in "$PASSFILE" "$ENV_FILE" "$REDACTION_FILE"; do
  [ -f "$protected" ] && [ ! -L "$protected" ] || die 'arquivo protegido ausente ou irregular' 15
  [ "$(stat -c '%a' -- "$protected")" = '600' ] || die 'arquivo protegido sem modo 0600' 15
  [ "$(stat -c '%u' -- "$protected")" = "$(id -u)" ] || die 'arquivo protegido com owner divergente' 15
done
[ "$(LC_ALL=C wc -l < "$PASSFILE" | tr -d ' ')" = '1' ] || die 'PGPASSFILE nao contem exatamente uma linha' 15

unset HOMOLOG_DATABASE_URL
[ "${HOMOLOG_DATABASE_URL+set}" != 'set' ] || die 'HOMOLOG_DATABASE_URL permaneceu no ambiente' 9

[ "$(command -v psql)" = '/usr/local/bin/psql' ] || die 'psql endurecido nao resolvido no caminho fixo' 10
PSQL_PATH='/usr/local/bin/psql'
[ -f "$PSQL_PATH" ] && [ ! -L "$PSQL_PATH" ] && [ -x "$PSQL_PATH" ] || die 'psql fixo invalido' 10
[ "$(stat -c '%a' -- "$PSQL_PATH")" = '755' ] || die 'psql fixo sem modo 0755' 10
[ "$(stat -c '%U:%G' -- "$PSQL_PATH")" = 'root:root' ] || die 'psql fixo sem owner root:root' 10

PSQL_ARGS=(-X --no-psqlrc -qAt -F '|' -v ON_ERROR_STOP=1 -f "$SQL_FILE")
[ "${#PSQL_ARGS[@]}" -eq 9 ] \
  && [ "${PSQL_ARGS[0]}" = '-X' ] \
  && [ "${PSQL_ARGS[1]}" = '--no-psqlrc' ] \
  && [ "${PSQL_ARGS[2]}" = '-qAt' ] \
  && [ "${PSQL_ARGS[3]}" = '-F' ] \
  && [ "${PSQL_ARGS[4]}" = '|' ] \
  && [ "${PSQL_ARGS[5]}" = '-v' ] \
  && [ "${PSQL_ARGS[6]}" = 'ON_ERROR_STOP=1' ] \
  && [ "${PSQL_ARGS[7]}" = '-f' ] \
  && [ "${PSQL_ARGS[8]}" = "$SQL_FILE" ] \
  || die 'argumentos psql divergentes' 11

# O launcher recebe apenas caminhos fixos/não sensíveis em argv, lê o ambiente 0600
# e substitui o próprio processo por psql. Não há SQL por stdin, heredoc ou -c.
set +e
env -i HOME="$TMPDIR_RUN" LC_ALL=C.UTF-8 PATH="$SAFE_PATH" \
  python3 - "$ENV_FILE" "$PSQL_PATH" "$STDOUT_RAW" "$STDERR_RAW" "${PSQL_ARGS[@]}" <<'PYLAUNCH'
import json, os, sys
env_path, executable, stdout_path, stderr_path, *args = sys.argv[1:]
with open(env_path, encoding='utf-8') as handle:
    child_env = json.load(handle)
out_fd = os.open(stdout_path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
err_fd = os.open(stderr_path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
os.dup2(out_fd, 1)
os.dup2(err_fd, 2)
os.close(out_fd)
os.close(err_fd)
os.execve(executable, [executable, *args], child_env)
PYLAUNCH
PSQL_RC=$?
set -e

set +e
python3 - "$STDOUT_RAW" "$STDERR_RAW" "$REDACTION_FILE" "$SANITIZED" "$PSQL_RC" <<'PYVALIDATE'
import json, os, re, sys
stdout_path, stderr_path, redaction_path, output_path, rc_text = sys.argv[1:]
psql_rc = int(rc_text)
allowed = {
    'Q1_SCHEMA', 'Q2_RELATION', 'Q3_COLUMN', 'Q4_EXPECTED_OBJECT',
    'Q5_ALTERNATIVE_RELATION_COUNT', 'Q6_ALTERNATIVE_COLUMN_COUNT'
}
def read_bytes(path):
    with open(path, 'rb') as handle:
        return handle.read()
def unsafe_bytes(data):
    if b'\x00' in data or b'\x1b' in data or b'\r' in data:
        return True
    return any((byte < 0x20 and byte not in (0x09, 0x0a)) or byte == 0x7f for byte in data)
raw_out = read_bytes(stdout_path)
raw_err = read_bytes(stderr_path)
if unsafe_bytes(raw_out) or unsafe_bytes(raw_err) or re.search(rb'\x1b\[[0-?]*[ -/]*[@-~]', raw_out + raw_err):
    raise SystemExit(95)
try:
    out_text = raw_out.decode('utf-8')
    err_text = raw_err.decode('utf-8')
except UnicodeDecodeError:
    raise SystemExit(95)
useful = [line for line in out_text.splitlines() if line.strip()]
if not useful or useful[0] != 'READ_ONLY_CHECK|t' or useful.count('READ_ONLY_CHECK|t') != 1:
    raise SystemExit(94)
validated = []
for line in useful[1:]:
    try:
        obj = json.loads(line)
    except json.JSONDecodeError:
        raise SystemExit(95)
    if not isinstance(obj, dict) or obj.get('record_type') not in allowed:
        raise SystemExit(95)
    if any(ord(ch) < 0x20 and ch not in ('\t', '\n') for ch in json.dumps(obj, ensure_ascii=False)):
        raise SystemExit(95)
    validated.append(json.dumps(obj, ensure_ascii=False, sort_keys=True, separators=(',', ':')))
with open(redaction_path, encoding='utf-8') as handle:
    sensitive = json.load(handle)
def redact_literal(text):
    for key in ('uri', 'password', 'user', 'host'):
        value = sensitive.get(key)
        if value:
            text = text.replace(value, '[REDACTED]')
    return text
safe_err = redact_literal(err_text)
combined = '\n'.join(validated) + '\n' + safe_err
residual = (
    re.search(r'postgres(?:ql)?://', combined, re.I)
    or re.search(r'(?i)(password|passwd|pwd)\s*[=:]', combined)
    or sensitive.get('password') and sensitive['password'] in combined
    or sensitive.get('user') and sensitive['user'] in combined
    or sensitive.get('host') and sensitive['host'] in combined
)
if residual:
    raise SystemExit(95)
status = {'record_type': 'PSQL_STATUS', 'psql_rc': psql_rc}
diagnostic = {'record_type': 'PSQL_DIAGNOSTIC', 'message': 'sem stderr' if not safe_err.strip() else 'stderr sanitizado e retido'}
fd = os.open(output_path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
with os.fdopen(fd, 'w', encoding='utf-8', newline='') as handle:
    handle.write('READ_ONLY_CHECK|t\n')
    for line in validated:
        handle.write(line + '\n')
    handle.write(json.dumps(status, separators=(',', ':')) + '\n')
    handle.write(json.dumps(diagnostic, separators=(',', ':')) + '\n')
os.chmod(output_path, 0o600)
PYVALIDATE
VALIDATION_RC=$?
set -e

if [ "$VALIDATION_RC" -eq 94 ]; then
  die 'confirmacao read-only invalida; saida bloqueada' 94
fi
if [ "$VALIDATION_RC" -ne 0 ]; then
  die 'saida reprovada pela validacao de seguranca; saida bloqueada' 95
fi

cat -- "$SANITIZED"
case "$PSQL_RC" in
  0) exit 0 ;;
  1) exit 21 ;;
  2) exit 22 ;;
  3) exit 23 ;;
  130) exit 25 ;;
  143) exit 26 ;;
  *) exit 24 ;;
esac
