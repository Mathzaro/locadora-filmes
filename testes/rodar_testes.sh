#!/usr/bin/env bash
# =============================================================
# Arquivo: testes/rodar_testes.sh
# Descrição: recria o banco do zero e roda TODOS os testes.
#
# Uso (na raiz do projeto):
#   ./testes/rodar_testes.sh            # usa o banco "locadora_teste"
#   ./testes/rodar_testes.sh meu_banco  # usa outro nome de banco
#
# A conexão segue as variáveis padrão do PostgreSQL (PGHOST,
# PGPORT, PGUSER, PGPASSWORD). É o mesmo script que o GitHub
# Actions roda a cada push (.github/workflows/testes-sql.yml).
# =============================================================

# -e: para no primeiro erro | -u: erro se usar variável não definida
# -o pipefail: um erro no meio de um "|" também conta como erro
set -euo pipefail

BANCO="${1:-locadora_teste}"

# Esconde os avisos (NOTICE) do tipo "table does not exist, skipping"
export PGOPTIONS="-c client_min_messages=warning"

# ON_ERROR_STOP=1 faz o psql sair com erro (código != 0) se algum
# comando ou ASSERT falhar; -q deixa a saída mais limpa.
PSQL=(psql -X -q -v ON_ERROR_STOP=1 -d "$BANCO")

echo "==> Recriando o banco '$BANCO'"
dropdb --if-exists "$BANCO"
createdb "$BANCO"

echo "==> Carregando os scripts de sql/"
for arquivo in sql/*.sql; do
    echo "    $arquivo"
    # a saída das consultas de exemplo não interessa aqui
    "${PSQL[@]}" -f "$arquivo" > /dev/null
done

echo "==> Rodando os testes"
for teste in testes/teste_*.sql; do
    echo "--- $teste"
    "${PSQL[@]}" -f "$teste"
done

echo "==> Todos os testes passaram."
