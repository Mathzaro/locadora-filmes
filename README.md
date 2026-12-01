# 🎬 Locadora de Filmes — Banco de Dados

[![Testes SQL](https://github.com/Mathzaro/locadora-filmes/actions/workflows/testes-sql.yml/badge.svg)](https://github.com/Mathzaro/locadora-filmes/actions/workflows/testes-sql.yml)

Modelagem e implementação de um banco de dados relacional para uma locadora de filmes, com cadastro de clientes, catálogo, controle de cópias físicas, locações e pagamentos.

Projeto de estudo desenvolvido para praticar **modelagem relacional e SQL** (PostgreSQL).

## 📌 O que o banco resolve

- Saber quais filmes estão disponíveis para locação agora
- Controlar locações em aberto e calcular dias de atraso
- Descobrir os filmes mais alugados
- Ver quanto cada cliente já gastou e quais locações ainda não foram pagas
- Acompanhar o faturamento por forma de pagamento

## 🗂️ Modelo de dados

```mermaid
erDiagram
    CLIENTE ||--o{ LOCACAO : faz
    COPIA   ||--o{ LOCACAO : "é alugada em"
    FILME   ||--|{ COPIA   : possui
    FILME   ||--o{ FILME_GENERO : classificado
    GENERO  ||--o{ FILME_GENERO : agrupa
    LOCACAO ||--o{ PAGAMENTO : recebe

    CLIENTE { int id_cliente PK
              varchar nome
              char cpf UK
              varchar email UK }
    FILME   { int id_filme PK
              varchar titulo
              smallint ano_lancamento
              numeric valor_diaria }
    GENERO  { int id_genero PK
              varchar nome UK }
    COPIA   { int id_copia PK
              int id_filme FK
              varchar midia
              boolean disponivel }
    LOCACAO { int id_locacao PK
              int id_cliente FK
              int id_copia FK
              date data_prevista
              date data_devolucao }
    PAGAMENTO { int id_pagamento PK
                int id_locacao FK
                numeric valor
                varchar forma }
```

**Decisões de modelagem**

- **Filme × Cópia:** o filme é o título do catálogo; a cópia é o DVD/Blu-ray físico. Assim uma locadora pode ter várias cópias do mesmo filme.
- **Filme × Gênero (N:N):** um filme pode ter mais de um gênero, por isso a tabela `filme_genero`.
- **Restrições (`CHECK`)** garantem dados válidos: CPF com 11 dígitos, classificação indicativa válida, datas coerentes e valores positivos.
- **Índices** nas colunas mais usadas em buscas e `JOIN`s.

## 🚀 Como executar

Pré-requisito: [PostgreSQL](https://www.postgresql.org/download/) instalado.

```bash
createdb locadora
psql -d locadora -f sql/01_schema.sql
psql -d locadora -f sql/02_dados.sql
psql -d locadora -f sql/03_consultas.sql
psql -d locadora -f sql/04_views.sql
psql -d locadora -f sql/05_funcoes.sql
psql -d locadora -f sql/06_triggers.sql
```

## ✅ Testes automatizados

Todos os testes rodam com um comando só, que recria o banco do zero, carrega os scripts de `sql/` e executa cada arquivo `testes/teste_*.sql`:

```bash
./testes/rodar_testes.sh
# ...
# --- testes/teste_01_schema.sql
# OK: todos os testes do schema passaram.
# ...
# ==> Todos os testes passaram.
```

O mesmo script roda no **GitHub Actions** a cada push, num PostgreSQL 16 de verdade (`.github/workflows/testes-sql.yml`) — é o selo "Testes SQL" no topo desta página.

| Arquivo | O que garante |
|---------|---------------|
| `teste_01_schema.sql` | Cada `CHECK`, `UNIQUE`, `NOT NULL` e chave estrangeira recusa dados inválidos (pela constraint certa), aceita os valores no limite e `ON DELETE CASCADE/RESTRICT` funcionam |
| `teste_02_dados.sql` | Os dados de exemplo são coerentes entre tabelas (cópia alugada = indisponível, nenhum pagamento maior que a locação...) |
| `teste_04_views.sql` | Resultados das views, incluindo a armadilha do JOIN duplicado |
| `teste_05_funcoes.sql` | Cálculo de atraso e multa, erros e consistência com as views |
| `teste_06_triggers.sql` | A cópia fica indisponível/disponível sozinha ao locar, devolver, trocar de cópia ou apagar, e o banco recusa duas locações em aberto da mesma cópia |

Os testes que inserem dados rodam dentro de `BEGIN ... ROLLBACK`, então não sujam o banco. Para rodar um só: `psql -d locadora -v ON_ERROR_STOP=1 -f testes/teste_01_schema.sql`.

## 📁 Estrutura

```
locadora-filmes/
├── README.md
├── ESTUDO.md              # diário de estudo de cada etapa
├── .github/workflows/
│   └── testes-sql.yml     # CI: roda os testes a cada push
├── sql/
│   ├── 01_schema.sql      # tabelas, chaves e restrições
│   ├── 02_dados.sql       # dados de exemplo (fictícios)
│   ├── 03_consultas.sql   # consultas de negócio
│   ├── 04_views.sql       # views para relatórios
│   ├── 05_funcoes.sql     # funções de dias de atraso e multa
│   └── 06_triggers.sql    # trigger de disponibilidade da cópia
└── testes/
    ├── rodar_testes.sh      # recria o banco e roda todos os testes
    ├── teste_01_schema.sql  # testes das restrições do schema
    ├── teste_02_dados.sql   # consistência dos dados de exemplo
    ├── teste_04_views.sql   # testes das views com ASSERT
    ├── teste_05_funcoes.sql # testes das funções de multa
    └── teste_06_triggers.sql # testes da trigger de disponibilidade
```

## 📊 Views para relatórios

| View | Para que serve |
|------|----------------|
| `vw_filmes_disponiveis` | Filmes com pelo menos uma cópia livre, com gêneros e quantidade de cópias |
| `vw_locacoes_em_aberto` | Locações ainda não devolvidas, com dias de atraso calculados |
| `vw_locacoes_atrasadas` | Lista de cobrança (com telefone) — view construída sobre a anterior |
| `vw_resumo_clientes` | Total locado, total pago e saldo devedor de cada cliente |

```sql
SELECT cliente, telefone, titulo, dias_atraso
FROM vw_locacoes_atrasadas
ORDER BY dias_atraso DESC;
```

## 💰 Multa por atraso

Regra (fictícia): **cada dia de atraso custa a diária do filme + 50%** (`valor_diaria × 1,5`). Se a cópia já voltou, o atraso conta até a devolução; se não voltou, até hoje (ou até uma data informada, para simular).

| Função | O que faz |
|--------|-----------|
| `fn_dias_atraso(prevista, devolucao, referencia)` | Dias de atraso, nunca negativo (função pura, `IMMUTABLE`) |
| `fn_calcular_multa(id_locacao, referencia)` | Multa da locação em reais; erro claro se a locação não existir |
| `fn_taxa_multa()` | Guarda a taxa (1,5) em um lugar só |

```sql
-- lista de cobrança com a multa de cada locação atrasada
SELECT cliente, telefone, titulo, dias_atraso,
       fn_calcular_multa(id_locacao) AS multa
FROM vw_locacoes_atrasadas
ORDER BY multa DESC;

-- simulação: quanto a locação 7 vai dever se voltar em 30/11?
SELECT fn_calcular_multa(7, DATE '2026-11-30');
```

## ⚙️ Disponibilidade automática (trigger)

A coluna `copia.disponivel` não precisa mais ser atualizada na mão: a trigger `trg_locacao_disponibilidade` recalcula a disponibilidade sempre que uma locação é **criada, devolvida, trocada de cópia ou apagada**. A regra é uma só: *a cópia está disponível se não tem nenhuma locação em aberto*.

Além disso, o índice único parcial `uq_locacao_copia_em_aberto` impede que a **mesma cópia tenha duas locações em aberto** — mesmo que dois atendentes tentem alugar o mesmo DVD ao mesmo tempo.

| Objeto | O que faz |
|--------|-----------|
| `trg_locacao_disponibilidade` | Trigger `AFTER INSERT OR UPDATE OF id_copia, data_devolucao OR DELETE` em `locacao` |
| `fn_trg_locacao_disponibilidade()` | Função da trigger: usa `TG_OP`, `NEW` e `OLD` para saber quais cópias recalcular |
| `fn_sincronizar_disponibilidade(id_copia)` | Recalcula uma cópia; também serve para consertar dados antigos |
| `uq_locacao_copia_em_aberto` | Índice `UNIQUE (id_copia) WHERE data_devolucao IS NULL` |

```sql
INSERT INTO locacao (id_cliente, id_copia, data_prevista, valor_total)
VALUES (1, 1, CURRENT_DATE + 2, 9.00);              -- cópia 1 fica indisponível sozinha

UPDATE locacao SET data_devolucao = CURRENT_DATE
 WHERE id_copia = 1 AND data_devolucao IS NULL;      -- e volta a ficar disponível

INSERT INTO locacao (id_cliente, id_copia, data_prevista, valor_total)
VALUES (2, 3, CURRENT_DATE + 2, 9.00);
-- ERRO se a cópia 3 já estiver alugada: viola uq_locacao_copia_em_aberto
```

## 🔍 Exemplo de consulta

Locações em aberto com dias de atraso:

```sql
SELECT cl.nome, f.titulo, l.data_prevista,
       GREATEST(CURRENT_DATE - l.data_prevista, 0) AS dias_atraso
FROM locacao l
JOIN cliente cl ON cl.id_cliente = l.id_cliente
JOIN copia c    ON c.id_copia    = l.id_copia
JOIN filme f    ON f.id_filme    = c.id_filme
WHERE l.data_devolucao IS NULL
ORDER BY dias_atraso DESC;
```

## 🛣️ Próximos passos

- [x] Views para relatórios (`vw_filmes_disponiveis`, `vw_locacoes_em_aberto`, `vw_locacoes_atrasadas`, `vw_resumo_clientes`) + testes
- [x] Funções para calcular dias de atraso e multa (`fn_dias_atraso`, `fn_calcular_multa`) + testes
- [x] Testes das restrições do schema e da consistência dos dados + todos os testes rodando no GitHub Actions (CI com PostgreSQL)
- [x] Trigger que atualiza a disponibilidade da cópia automaticamente + índice único parcial (uma locação em aberto por cópia) + testes
- [ ] Procedure para registrar locação e devolução (com mensagem de erro amigável quando a cópia já está alugada)
- [ ] Trigger de auditoria: guardar em uma tabela de histórico quem/quando alterou locações
- [ ] Registrar a multa cobrada na devolução (coluna ou tabela própria, usando `fn_calcular_multa`)
- [ ] Interface em Python para consultar o banco

## 🛠️ Tecnologias

PostgreSQL · SQL · PL/pgSQL (funções, triggers e testes com ASSERT) · Bash · GitHub Actions (CI)

---
Feito por **Matheus de Freitas Cunha**
