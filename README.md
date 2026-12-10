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
              date data_devolucao
              numeric valor_total
              numeric valor_multa }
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
psql -d locadora -f sql/07_procedures.sql
psql -d locadora -f sql/08_pagamentos.sql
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
| `esperado/03_consultas.out` | **Teste de regressão (snapshot):** roda as 7 consultas de `03_consultas.sql` com uma data fixa e compara a saída inteira com a saída guardada — se uma consulta mudar o resultado, a ordem ou o formato, o `diff` aparece e o teste falha |
| `teste_01_schema.sql` | Cada `CHECK` (incluindo as regras da multa), `UNIQUE`, `NOT NULL` e chave estrangeira recusa dados inválidos (pela constraint certa), aceita os valores no limite e `ON DELETE CASCADE/RESTRICT` funcionam |
| `teste_02_dados.sql` | Os dados de exemplo são coerentes entre tabelas (cópia alugada = indisponível, nenhum pagamento maior que a locação, multa gravada = multa calculada...) |
| `teste_04_views.sql` | Resultados das views, incluindo a armadilha do JOIN duplicado |
| `teste_05_funcoes.sql` | Cálculo de atraso e multa, erros e consistência com as views |
| `teste_06_triggers.sql` | A cópia fica indisponível/disponível sozinha ao locar, devolver, trocar de cópia ou apagar, e o banco recusa duas locações em aberto da mesma cópia |
| `teste_07_procedures.sql` | Locação e devolução pelas procedures: valor, prazo (limites 1 e 7 dias), multa gravada (e que não muda com reajuste da diária), e cada regra recusando com o código de erro e a mensagem certos, sem gravar nada pela metade |
| `teste_08_pagamentos.sql` | Saldo da locação (diárias + multa − pagamentos), pagamento parcial e quitação, limite de pagar exatamente o saldo (1 centavo a mais é recusado), entradas inválidas com o erro certo e saldo por locação batendo com `vw_resumo_clientes` |

Os testes que inserem dados rodam dentro de `BEGIN ... ROLLBACK`, então não sujam o banco. Para rodar um só: `psql -d locadora -v ON_ERROR_STOP=1 -f testes/teste_01_schema.sql`.

**Dois estilos de teste.** Os arquivos `teste_*.sql` usam `ASSERT` (cada linha diz o que espera). Já as consultas de relatório são testadas por **snapshot**, como o próprio PostgreSQL faz com o `pg_regress`: a saída esperada fica em `testes/esperado/` e o script compara com `diff`. Quando uma consulta muda **de propósito**, regrave a saída e revise o diff antes do commit:

```bash
ATUALIZAR_ESPERADO=1 ./testes/rodar_testes.sh
git diff testes/esperado/
```

A consulta de atraso usa a variável `:data_ref` do psql (padrão: hoje), por isso o teste consegue fixar a data em 24/11/2026:

```bash
psql -d locadora -v "data_ref=DATE '2026-11-24'" -f sql/03_consultas.sql
```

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
│   ├── 06_triggers.sql    # trigger de disponibilidade da cópia
│   ├── 07_procedures.sql  # procedures de locação e devolução
│   └── 08_pagamentos.sql  # saldo da locação e procedure de pagamento
└── testes/
    ├── rodar_testes.sh      # recria o banco e roda todos os testes
    ├── esperado/
    │   └── 03_consultas.out # saída esperada das consultas (snapshot)
    ├── teste_01_schema.sql  # testes das restrições do schema
    ├── teste_02_dados.sql   # consistência dos dados de exemplo
    ├── teste_04_views.sql   # testes das views com ASSERT
    ├── teste_05_funcoes.sql # testes das funções de multa
    ├── teste_06_triggers.sql # testes da trigger de disponibilidade
    ├── teste_07_procedures.sql # testes das procedures de locação e devolução
    └── teste_08_pagamentos.sql # testes do saldo e da procedure de pagamento
```

## 📊 Views para relatórios

| View | Para que serve |
|------|----------------|
| `vw_filmes_disponiveis` | Filmes com pelo menos uma cópia livre, com gêneros e quantidade de cópias |
| `vw_locacoes_em_aberto` | Locações ainda não devolvidas, com dias de atraso calculados |
| `vw_locacoes_atrasadas` | Lista de cobrança (com telefone) — view construída sobre a anterior |
| `vw_resumo_clientes` | Total locado, multas cobradas, total pago e saldo devedor de cada cliente |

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

### Multa registrada na devolução

Calcular a multa na hora serve para a **cobrança** de quem ainda está com o filme. Mas, depois que a cópia volta, a multa vira um **valor cobrado** — e precisa ficar registrado. Por isso `sp_registrar_devolucao` grava a multa na coluna `locacao.valor_multa`, no mesmo `UPDATE` da data de devolução.

- Se a diária do filme for reajustada (ou a taxa mudar) depois, `fn_calcular_multa` passa a dar outro número, mas `valor_multa` continua com o que foi cobrado — o teste prova isso.
- `NULL` = locação em aberto (multa ainda não cobrada); `0.00` = devolveu no prazo.
- Duas restrições protegem a coluna: `ck_locacao_multa_valor` (nunca negativa) e `ck_locacao_multa_devolvida` (só existe multa em locação devolvida).
- `vw_resumo_clientes` ganhou `total_multas`, e o saldo devedor passou a ser **locações + multas cobradas − pagamentos**. Nos dados de exemplo, o Bruno pagou a locação atrasada mas ainda deve R$ 9,00 de multa.

```sql
SELECT id_locacao, data_prevista, data_devolucao, valor_total, valor_multa
FROM locacao
WHERE valor_multa > 0;

SELECT nome, total_locado, total_multas, total_pago, saldo_devedor
FROM vw_resumo_clientes
WHERE saldo_devedor > 0;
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

## 🧾 Locação e devolução (procedures)

Em vez de escrever `INSERT`s e `UPDATE`s na mão, o atendimento usa dois comandos que aplicam as regras da locadora e respondem com mensagens claras:

```sql
CALL sp_registrar_locacao(1, 2, 3);   -- cliente 1 leva a cópia 2 por 3 dias
-- NOTICE:  Locação 10 registrada: "Cidade de Deus" para Ana Souza, devolver até 06/12/2026. Valor: R$ 19.50.

CALL sp_registrar_devolucao(10);       -- devolve hoje, mostra e grava a multa (se houver)

CALL sp_registrar_locacao(1, 4, 2);   -- cópia que já está fora
-- ERROR:  A cópia 4 de "O Auto da Compadecida" já está alugada (devolução prevista para 20/11/2026).
-- HINT:  Escolha outra cópia em vw_filmes_disponiveis.
```

| Regra | Erro (SQLSTATE) |
|-------|-----------------|
| Prazo de 1 a 7 dias | `22023` invalid_parameter_value |
| Cliente/cópia/locação precisa existir | `P0002` no_data_found |
| Cliente ativo e sem locação atrasada | `23514` check_violation |
| Cópia não pode estar alugada | `55006` object_in_use |
| Locação não pode ser devolvida duas vezes, nem antes da data da locação | `23514` / `22023` |

- O valor é calculado pelo banco (`diária × dias`) e a multa vem de `fn_calcular_multa` — a mesma regra dos relatórios — e fica gravada em `locacao.valor_multa`.
- A cópia é travada com `SELECT ... FOR UPDATE`: se dois atendentes tentarem alugar o mesmo DVD ao mesmo tempo, o segundo espera e recebe a mensagem amigável (testado com duas sessões).
- A disponibilidade continua sendo responsabilidade da trigger; a procedure só grava a locação.

## 💳 Pagamentos (sem pagar a mais)

O `CHECK` da tabela `pagamento` só garante valor positivo: nada impedia digitar R$ 90,00 em vez de R$ 9,00 e deixar o cliente com saldo negativo. Um `CHECK` não resolve, porque ele só enxerga a linha que está sendo gravada — e o devido depende de outras tabelas. Por isso o pagamento agora passa por uma procedure:

```sql
SELECT fn_saldo_locacao(2);                          -- 9.00 (multa do Bruno)

CALL sp_registrar_pagamento(2, 5.00, 'pix');
-- NOTICE:  Pagamento 9 registrado: R$ 5.00 (PIX) de Bruno Lima. Ainda faltam R$ 4.00.

CALL sp_registrar_pagamento(2, 10.00, 'DINHEIRO');
-- ERROR:  Pagamento de R$ 10.00 é maior que o saldo da locação 2 (R$ 4.00).
-- HINT:  Cobre no máximo R$ 4.00.
```

| Objeto | O que faz |
|--------|-----------|
| `fn_saldo_locacao(id_locacao)` | Quanto falta pagar: `valor_total + valor_multa − pagamentos` (`NULL` se a locação não existir) |
| `sp_registrar_pagamento(id_locacao, valor, forma, data)` | Grava o pagamento e devolve o id e o saldo restante (`INOUT`) |

| Regra | Erro (SQLSTATE) |
|-------|-----------------|
| Valor maior que zero, no máximo 2 casas decimais | `22023` invalid_parameter_value |
| Forma PIX, DINHEIRO, CREDITO ou DEBITO (aceita minúsculas) | `22023` |
| Locação precisa existir | `P0002` no_data_found |
| Pagamento não pode ser antes da locação | `22023` |
| Locação já quitada / valor maior que o saldo | `23514` check_violation |

- Pagamento parcial é permitido; pagar **exatamente** o saldo quita a locação.
- Locação em aberto ainda não tem multa: ela só vira dívida na devolução, quando `sp_registrar_devolucao` grava `valor_multa`.
- A locação é travada com `SELECT ... FOR UPDATE`: se dois caixas pagarem a mesma locação ao mesmo tempo, o segundo espera e recebe "já está quitada" (testado com duas sessões).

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
- [x] Procedures para registrar locação e devolução (`sp_registrar_locacao`, `sp_registrar_devolucao`) com regras de negócio, mensagens de erro amigáveis e testes
- [x] Testes de regressão (snapshot) das consultas de `03_consultas.sql`, com data de referência fixa e saída comparada por `diff` no CI
- [ ] Trigger de auditoria: guardar em uma tabela de histórico quem/quando alterou locações
- [x] Registrar a multa cobrada na devolução (coluna `valor_multa`, gravada por `sp_registrar_devolucao`) + saldo com multas em `vw_resumo_clientes` + testes
- [x] Procedure de pagamento (`sp_registrar_pagamento`) que não deixa pagar mais do que o devido (valor da locação + multa gravada) + `fn_saldo_locacao` + testes
- [ ] Trigger em `pagamento` que aplica a regra do saldo também em `INSERT` direto (hoje só quem usa a procedure é protegido)
- [ ] View `vw_contas_a_receber`: locações com saldo em aberto, por cliente, com dias desde a devolução
- [ ] Interface em Python para consultar o banco

## 🛠️ Tecnologias

PostgreSQL · SQL · PL/pgSQL (funções, procedures, triggers e testes com ASSERT) · Bash · GitHub Actions (CI)

---
Feito por **Matheus de Freitas Cunha**
