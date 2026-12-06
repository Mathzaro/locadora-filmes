#!/usr/bin/env bash
# =============================================================
# Arquivo: testes/rodar_testes.sh
# Descrição: recria o banco do zero e roda TODOS os testes.
#
# Uso (na raiz do projeto):
#   ./testes/rodar_testes.sh            # usa o banco "locadora_teste"
#   ./testes/rodar_testes.sh meu_banco  # usa outro nome de banco
#
# São dois tipos de teste:
#   1) testes/teste_*.sql  -> blocos com ASSERT (o teste diz o que
#      espera em cada linha);
#   2) testes/esperado/*.out -> testes de REGRESSÃO (snapshot): roda
#      o script de sql/ com o mesmo nome e compara a saída inteira
#      com a saída guardada. Qualquer diferença = teste falhou.
#
# Para regravar as saídas esperadas depois de uma mudança
# INTENCIONAL numa consulta (confira o diff antes do commit!):
#   ATUALIZAR_ESPERADO=1 ./testes/rodar_testes.sh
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

echo "==> Rodando os testes de regressão (comparando saídas)"
# Data fixa para as consultas que dependem de "hoje": assim a saída
# é igual em qualquer dia em que o teste rodar.
DATA_REF="DATE '2026-11-24'"

for esperado in testes/esperado/*.out; do
    nome="$(basename "$esperado" .out)"   # ex.: 03_consultas
    script="sql/$nome.sql"
    echo "--- $script x $esperado"

    # Configurações fixas para a saída não mudar de máquina para
    # máquina: idioma das mensagens, codificação e formato de data.
    # -e mostra cada consulta antes do resultado (fica fácil ler o .out).
    obtido="$(LC_MESSAGES=C PGCLIENTENCODING=UTF8 PGDATESTYLE=ISO \
        "${PSQL[@]}" -e -v "data_ref=$DATA_REF" -f "$script")"

    if [[ "${ATUALIZAR_ESPERADO:-0}" == "1" ]]; then
        printf '%s\n' "$obtido" > "$esperado"
        echo "    saída esperada regravada"
    elif ! diff -u "$esperado" <(printf '%s\n' "$obtido"); then
        echo "FALHOU: a saída de $script mudou (linhas com - = esperado, + = obtido)."
        echo "Se a mudança foi intencional: ATUALIZAR_ESPERADO=1 ./testes/rodar_testes.sh"
        exit 1
    else
        echo "OK: a saída é igual à esperada."
    fi
done

echo "==> Todos os testes passaram."
