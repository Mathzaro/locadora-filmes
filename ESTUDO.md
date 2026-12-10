# 📚 Diário de estudo — Locadora de Filmes

Registro do que foi feito em cada etapa, por que foi feito e o que estudar para explicar o projeto em uma entrevista.

---

## 24/11/2026 — Views para relatórios + testes automatizados

### O que mudou
- Novo arquivo `sql/04_views.sql` com 4 views:
  - `vw_filmes_disponiveis` — filmes com pelo menos uma cópia livre;
  - `vw_locacoes_em_aberto` — locações não devolvidas com `dias_atraso`;
  - `vw_locacoes_atrasadas` — filtra a view anterior (lista de cobrança);
  - `vw_resumo_clientes` — total locado, total pago e saldo devedor por cliente.
- Novo arquivo `testes/teste_04_views.sql`: insere dados de teste, confere os resultados das views com `ASSERT` e desfaz tudo com `ROLLBACK`.
- `sql/01_schema.sql`: os `DROP TABLE` agora usam `CASCADE`, porque o PostgreSQL não deixa apagar uma tabela que tem view dependendo dela.

### Por que
As consultas de relatório (o que está disponível, quem está atrasado, quem deve) eram repetidas com vários `JOIN`s. Com views, quem usa o banco escreve só `SELECT * FROM vw_locacoes_atrasadas`, e se a regra mudar, muda em um lugar só. Os testes garantem que as views continuam certas quando o projeto evoluir.

### Conceitos envolvidos
- **VIEW:** consulta salva com nome. Não guarda dados; roda a consulta toda vez. (Diferente de `MATERIALIZED VIEW`, que guarda o resultado e precisa de `REFRESH`.)
- **View sobre view:** `vw_locacoes_atrasadas` reaproveita `vw_locacoes_em_aberto`.
- **`HAVING` x `WHERE`:** `WHERE` filtra linhas antes do `GROUP BY`; `HAVING` filtra grupos depois.
- **`COUNT(...) FILTER (WHERE ...)`:** conta só as linhas que atendem a uma condição.
- **Armadilha do JOIN duplicado (fan-out):** juntar locação com pagamento e somar `valor_total` conta a mesma locação várias vezes se ela tiver 2 pagamentos. Solução usada: somar cada tabela separadamente em uma CTE (`WITH`) e só depois juntar.
- **CTE (`WITH`):** dá nome a uma subconsulta para deixar o SQL mais legível.
- **Testes em SQL:** `BEGIN ... ROLLBACK` deixa o banco como estava; datas relativas (`CURRENT_DATE - 3`) fazem o teste passar em qualquer dia; `ASSERT` interrompe com mensagem clara quando algo está errado. Conferi que o teste realmente falha se a view for escrita com o JOIN ingênuo.

### Para rodar hoje
```bash
psql -d locadora -f sql/01_schema.sql
psql -d locadora -f sql/02_dados.sql
psql -d locadora -f sql/04_views.sql
psql -d locadora -v ON_ERROR_STOP=1 -f testes/teste_04_views.sql
```
Exercício: troque a `vw_resumo_clientes` por uma versão com um JOIN só entre `cliente`, `locacao` e `pagamento` e rode o teste de novo para ver ele falhar.

### Perguntas de entrevista
1. **Uma view deixa a consulta mais rápida?**
   Não por si só: a view comum só guarda o texto da consulta, e o PostgreSQL executa a consulta original toda vez. O ganho é de organização, reuso e segurança (dar acesso só à view). Para desempenho, usaria índices ou uma `MATERIALIZED VIEW`, sabendo que ela precisa ser atualizada com `REFRESH MATERIALIZED VIEW`.

2. **Por que você não fez um JOIN só entre cliente, locação e pagamento no resumo financeiro?**
   Porque uma locação com dois pagamentos apareceria duas vezes no resultado e o `SUM(valor_total)` ficaria em dobro. Por isso somei locações e pagamentos separadamente (em CTEs agrupadas por cliente) e só depois juntei — e escrevi um teste com dois pagamentos na mesma locação para provar que o valor está certo.

---

## 26/11/2026 — Funções de dias de atraso e multa

### O que mudou
- Novo arquivo `sql/05_funcoes.sql` com 3 funções:
  - `fn_taxa_multa()` — devolve a taxa 1,5 (diária + 50%), guardada em um lugar só;
  - `fn_dias_atraso(prevista, devolucao, referencia)` — dias de atraso, nunca negativo;
  - `fn_calcular_multa(id_locacao, referencia)` — busca a locação e a diária do filme e devolve a multa em reais.
- Novo arquivo `testes/teste_05_funcoes.sql`: testa atraso, devolução no prazo e antes do prazo, locação já devolvida (a multa não cresce com o tempo), simulação com data futura, erro para locação inexistente e se a função concorda com a `vw_locacoes_em_aberto`.
- README com a seção "Multa por atraso" e o item marcado em "Próximos passos".

### Por que
O cálculo de atraso já existia dentro da view, mas a multa ia precisar ser repetida em relatórios, na futura procedure de devolução e em qualquer aplicação que use o banco. Com a regra em uma função, todos chamam o mesmo código e, se a taxa mudar, muda em um lugar só. O parâmetro `p_data_referencia` permite simular ("quanto vai dar se devolver dia 30?") e deixa a função fácil de testar.

### Conceitos envolvidos
- **`CREATE FUNCTION` em `LANGUAGE sql` x `plpgsql`:** SQL puro para cálculos simples; PL/pgSQL quando preciso de variáveis, `IF` e `RAISE`.
- **Volatilidade:** `IMMUTABLE` (só depende dos parâmetros, ex.: `fn_dias_atraso`), `STABLE` (lê tabelas, mas não altera nada, ex.: `fn_calcular_multa`) e `VOLATILE` (padrão; pode mudar dados ou dar resultados diferentes a cada chamada). Declarar certo ajuda o PostgreSQL a otimizar.
- **Parâmetro com `DEFAULT`:** `p_data_referencia DATE DEFAULT CURRENT_DATE` — o padrão é calculado na chamada.
- **`SELECT ... INTO` + `FOUND`:** carrega valores em variáveis e diz se achou alguma linha.
- **`RAISE EXCEPTION`:** erro com mensagem clara em vez de devolver `NULL` silenciosamente.
- **`COALESCE`, `GREATEST`, `ROUND`:** trata devolução nula, evita atraso negativo e arredonda para centavos.
- **Testando erros:** bloco `DO` com `EXCEPTION WHEN raise_exception` para confirmar que o erro acontece. Conferi que o teste falha se a função deixar o atraso ficar negativo.

### Para rodar hoje
```bash
psql -d locadora -f sql/05_funcoes.sql
psql -d locadora -v ON_ERROR_STOP=1 -f testes/teste_05_funcoes.sql
```
Exercício: mude `fn_taxa_multa()` para devolver `2.0` e rode o teste. Quais asserts quebram? Por que os de "sem multa" continuam passando?

### Perguntas de entrevista
1. **Qual a diferença entre `IMMUTABLE`, `STABLE` e `VOLATILE`?**
   `IMMUTABLE` sempre dá o mesmo resultado para os mesmos parâmetros e não lê tabelas; `STABLE` não altera dados e dá o mesmo resultado dentro de uma consulta, mas pode ler tabelas; `VOLATILE` pode mudar a cada chamada ou alterar dados. Por isso `fn_dias_atraso` é `IMMUTABLE` e `fn_calcular_multa`, que lê `locacao` e `filme`, é `STABLE`.

2. **Por que colocar a regra da multa no banco e não na aplicação?**
   Assim todo sistema que usa o banco (relatório, procedure, app) calcula igual, e a regra muda em um lugar só. A desvantagem é que lógica no banco é mais difícil de versionar e testar se não houver disciplina — por isso o script está no Git e tem testes automatizados. Em muitos times a regra fica na aplicação; o importante é não duplicar.

---

## 29/11/2026 — QA: testes do schema, dos dados e CI no GitHub Actions

### O que mudou
- Novo `testes/teste_01_schema.sql`: testa **cada restrição** do `01_schema.sql`.
  - Casos inválidos (CPF com letra, ano 1887, classificação '13', mídia 'VHS', forma 'BOLETO', data prevista antes da locação, FK para id inexistente...) precisam ser recusados **pela constraint certa** — o teste confere o nome dela.
  - Casos válidos no limite (ano 1888 e 2100, dois clientes sem e-mail, locação e devolução no mesmo dia, valor zero) precisam ser aceitos.
  - `ON DELETE RESTRICT` (não apaga cliente com histórico, filme com cópia, gênero em uso) e `ON DELETE CASCADE` (apagar locação apaga os pagamentos; apagar filme apaga as ligações com gêneros).
- Novo `testes/teste_02_dados.sql`: confere regras **entre tabelas** que o schema sozinho não garante (cópia com locação em aberto = indisponível e vice-versa, cópia com no máximo uma locação em aberto, todo filme com cópia e gênero, pagamento não maior que a locação nem antes dela, locação depois do cadastro do cliente).
- Novo `testes/rodar_testes.sh`: recria o banco do zero, carrega `sql/*.sql` e roda todos os `testes/teste_*.sql`, parando no primeiro erro.
- Novo `.github/workflows/testes-sql.yml`: o GitHub Actions sobe um PostgreSQL 16 e roda o script a cada push e pull request. Selo "Testes SQL" no README.

### Por que
As views e funções já tinham testes, mas o schema — a base de tudo — não. Se alguém apagasse um `CHECK` sem querer, nada avisaria. Além disso, os testes só rodavam se eu lembrasse de rodar. Com o CI, todo push é testado automaticamente num banco limpo, e o selo verde mostra para quem visita o repositório que o projeto funciona.

Conferi que os testes realmente pegam erros ("teste de mutação" manual): removi o `ck_filme_ano`, marquei uma cópia alugada como disponível e tirei o `ON DELETE CASCADE` do pagamento — nos três casos o teste falhou.

### Conceitos envolvidos
- **Teste negativo x positivo:** testar que o banco *recusa* o errado e *aceita* o certo. Uma regra apertada demais (ex.: recusar o ano 2100) também é bug.
- **Valores no limite (boundary testing):** `BETWEEN 1888 AND 2100` inclui as pontas; os erros costumam estar nelas.
- **Captura de erro em PL/pgSQL:** `BEGIN ... EXCEPTION WHEN OTHERS` + `GET STACKED DIAGNOSTICS` para ler `CONSTRAINT_NAME` e `RETURNED_SQLSTATE` (ex.: `23502` = violação de NOT NULL, `23505` = UNIQUE, `23503` = FK, `23514` = CHECK).
- **SQL dinâmico (`EXECUTE`):** roda um comando recebido como texto. Usei dollar quoting (`$q$...$q$`) para não precisar escapar aspas.
- **`pg_temp`:** schema temporário da sessão; a função auxiliar some sozinha quando a conexão fecha.
- **`NULL` e `UNIQUE`:** no PostgreSQL vários `NULL` não violam `UNIQUE`, porque `NULL` não é igual a nada.
- **CI (Integração Contínua):** a cada push, um servidor limpo baixa o código e roda os testes. `services:` sobe o PostgreSQL num container; `health-cmd pg_isready` espera o banco ficar pronto.
- **Bash defensivo:** `set -euo pipefail` faz o script parar no primeiro erro; `ON_ERROR_STOP=1` faz o `psql` devolver código de erro quando um `ASSERT` falha — é isso que deixa o check vermelho.

### Para rodar hoje
```bash
./testes/rodar_testes.sh
```
Depois abra a aba **Actions** do repositório no GitHub e veja o workflow "Testes SQL" rodando.
Exercício: em um banco de teste, rode `ALTER TABLE filme DROP CONSTRAINT ck_filme_ano;` e depois `psql -d locadora_teste -v ON_ERROR_STOP=1 -f testes/teste_01_schema.sql`. Leia a mensagem de erro e explique qual linha do teste pegou o problema.

### Perguntas de entrevista
1. **Por que testar restrições que o próprio banco já garante?**
   Porque o teste não testa o PostgreSQL, testa *o meu schema*: garante que a regra existe, está escrita certo e não foi removida sem querer numa mudança futura. Também documenta as regras de negócio em forma executável — quem lê o teste vê exemplos do que é aceito e do que não é.

2. **O que acontece no seu projeto quando alguém faz um push que quebra uma regra?**
   O GitHub Actions sobe um PostgreSQL limpo, roda todos os scripts e testes; o `ASSERT` que falha para o `psql` com código de erro (`ON_ERROR_STOP=1`), o script sai com erro (`set -e`) e o check fica vermelho no commit/PR, mostrando a mensagem do teste que falhou. Assim o erro aparece antes de chegar em produção.

---

## 01/12/2026 — Trigger de disponibilidade da cópia

### O que mudou
- Novo arquivo `sql/06_triggers.sql`:
  - `fn_sincronizar_disponibilidade(id_copia)` — recalcula se a cópia está livre (`disponivel = não existe locação em aberto`);
  - `fn_trg_locacao_disponibilidade()` + trigger `trg_locacao_disponibilidade` em `locacao` — dispara depois de `INSERT`, de `UPDATE` da cópia ou da devolução e de `DELETE`, e recalcula a(s) cópia(s) envolvida(s);
  - índice único parcial `uq_locacao_copia_em_aberto` — a mesma cópia não pode ter duas locações em aberto;
  - no fim, sincroniza todas as cópias que já existem.
- Novo `testes/teste_06_triggers.sql`: locar, devolver, desfazer devolução, inserir locação já devolvida (histórico), trocar a cópia de uma locação, apagar locação, várias linhas no mesmo comando, segunda locação da mesma cópia (recusada pela restrição certa) e `UPDATE OF` (mudar só o valor não dispara a trigger).
- `testes/teste_01_schema.sql` ajustado em dois pontos: o teste antigo esperava que a cópia 9201 continuasse "disponível" mesmo com uma locação em aberto — exatamente o erro que a trigger corrige. Agora esses casos usam uma cópia livre (9202).
- README: seção "Disponibilidade automática", comandos, tabela de testes e "Próximos passos".

### Por que
Antes, quem registrasse uma locação precisava lembrar de também fazer `UPDATE copia SET disponivel = FALSE` (o próprio `02_dados.sql` faz isso na mão). Esquecer uma vez = o sistema mostra como livre um DVD que está na casa do cliente. Com a trigger, o banco cuida disso sozinho, para qualquer aplicação que use o banco.

Escolhi **recalcular** a partir das locações (`NOT EXISTS`) em vez de "pôr FALSE no insert e TRUE na devolução": funciona igual para insert, update, delete e correções, e nunca fica fora de sincronia.

A trigger mantém a coluna certa, mas não impede dois aluguéis da mesma cópia. Para isso usei um **índice único parcial**, que é garantido pelo banco mesmo com acessos simultâneos.

Conferi que os testes pegam erros de verdade: sem a trigger, o teste falha no primeiro `ASSERT`; sem o índice, falha no teste da locação dupla. Também inverti `disponivel` de todas as cópias e rodei o `06_triggers.sql` de novo: a sincronização consertou tudo e o `teste_02_dados.sql` passou.

### Conceitos envolvidos
- **Trigger:** código que o banco roda sozinho quando acontece um evento (`INSERT`, `UPDATE`, `DELETE`) numa tabela. No PostgreSQL são duas peças: a **função** (`RETURNS TRIGGER`) e o **`CREATE TRIGGER`** que liga a função à tabela.
- **`BEFORE` x `AFTER`:** `BEFORE` roda antes de gravar e pode alterar ou cancelar a linha (`NEW`); `AFTER` roda depois que a linha já foi gravada e passou nos `CHECK`s — ideal para atualizar *outra* tabela, como aqui.
- **`FOR EACH ROW` x `FOR EACH STATEMENT`:** uma vez por linha afetada ou uma vez por comando.
- **`NEW`, `OLD`, `TG_OP`:** a linha depois, a linha antes e qual operação disparou. No `DELETE` só existe `OLD`; no `INSERT` só `NEW`.
- **`UPDATE OF coluna`:** a trigger só dispara se o comando mexer nessas colunas — evita trabalho à toa.
- **Índice único parcial (`WHERE`):** a unicidade vale só para as linhas que atendem à condição. Histórico pode repetir; locação em aberto, não.
- **Dado derivado (desnormalização):** `disponivel` poderia ser calculado sempre por consulta, mas guardar a coluna deixa as buscas mais simples e rápidas. O preço é mantê-la sincronizada — trabalho da trigger.
- **`PERFORM`:** em PL/pgSQL, executa um `SELECT` e descarta o resultado.

### Para rodar hoje
```bash
./testes/rodar_testes.sh
psql -d locadora -f sql/06_triggers.sql   # veja os SELECTs do exemplo: t -> f -> t
```
Exercício: rode `DROP TRIGGER trg_locacao_disponibilidade ON locacao;` num banco de teste e depois `psql -d locadora_teste -v ON_ERROR_STOP=1 -f testes/teste_06_triggers.sql`. Qual `ASSERT` falha? Depois rode `sql/06_triggers.sql` de novo e veja tudo voltar ao normal.

### Perguntas de entrevista
1. **Quando você usaria uma trigger e quais os cuidados?**
   Para manter regras que precisam valer para *qualquer* um que mexa na tabela, como dados derivados (a disponibilidade da cópia) ou auditoria. Cuidados: trigger é "invisível" (quem faz um `INSERT` não vê que outra tabela mudou), pode deixar operações em massa mais lentas e pode disparar outras triggers em cascata. Por isso a mantenho pequena, documentada e com testes.

2. **A trigger já marca a cópia como indisponível. Por que ainda criar o índice único parcial?**
   Porque a trigger só *atualiza* a coluna; ela não *impede* o segundo aluguel. E uma checagem do tipo "a cópia está livre?" feita por duas sessões ao mesmo tempo pode passar nas duas (condição de corrida). O índice único é verificado pelo próprio banco de forma atômica: a segunda locação em aberto da mesma cópia sempre é recusada.

---

## 03/12/2026 — Procedures de locação e devolução

### O que mudou
- Novo arquivo `sql/07_procedures.sql`:
  - `sp_registrar_locacao(id_cliente, id_copia, dias [, data_locacao] [, id_locacao INOUT])` — confere as regras, calcula valor e data prevista, grava a locação e devolve o id criado;
  - `sp_registrar_devolucao(id_locacao [, data_devolucao] [, multa INOUT])` — confere a locação, grava a devolução e devolve a multa (calculada por `fn_calcular_multa`);
  - `fn_prazo_maximo_dias()` — guarda o prazo máximo (7 dias) em um lugar só.
- Regras (fictícias): prazo de 1 a 7 dias; cliente precisa existir, estar ativo e não ter locação **atrasada** em aberto; cópia precisa existir e estar livre; não dá para devolver duas vezes nem com data antes da locação.
- Cada erro tem mensagem em português, uma dica (`HINT`) e um código padrão (`SQLSTATE`): `22023`, `P0002`, `23514` ou `55006`.
- Novo `testes/teste_07_procedures.sql`: caminho feliz da locação e da devolução (no prazo e com atraso), limites do prazo (1 e 7 passam; 0, 8, negativo e NULL não), cada regra recusando com o código e a mensagem certos, e "chamada recusada não grava nada".
- README: seção "Locação e devolução", comandos, tabela de testes e "Próximos passos" (dois itens novos: gravar a multa e procedure de pagamento).

### Por que
Antes, alugar era um `INSERT` cru: quem escrevesse o comando precisava calcular o valor e lembrar das regras, e se a cópia já estivesse fora recebia `duplicate key value violates unique constraint "uq_locacao_copia_em_aberto"` — mensagem que nenhum atendente entende. Agora o processo inteiro é um comando só, as regras ficam no banco (valem para qualquer aplicação) e o erro explica o que aconteceu e o que fazer.

Testes que fiz além dos automáticos:
- **Concorrência:** abri duas sessões; a primeira alugou a cópia 1 e ficou 3 s sem dar `COMMIT`; a segunda tentou alugar a mesma cópia, **esperou** o `FOR UPDATE` liberar e recebeu a mensagem amigável "já está alugada".
- **Mutação:** desliguei a regra de atraso e o teste falhou no bloco 5.
- O próprio teste achou um erro meu: as chamadas sem data usavam *hoje* (dezembro), então o cliente de teste já aparecia como atrasado. Corrigi passando datas fixas — teste não pode depender do dia em que roda.

### Conceitos envolvidos
- **Procedure x função:** procedure é chamada com `CALL` e representa uma ação; função é usada em `SELECT` e devolve um valor. Procedure pode dar `COMMIT`/`ROLLBACK` por dentro (não usei, para quem chama poder juntar locação + pagamento numa transação só).
- **Parâmetro `INOUT`:** é como a procedure devolve valores. No `psql` passamos `NULL` no lugar e o resultado aparece como uma linha; dentro de PL/pgSQL é obrigatório passar uma **variável** (senão: "argument is not writable").
- **`RAISE EXCEPTION ... USING ERRCODE, HINT`:** erro com código padrão (a aplicação decide o que fazer pelo código, sem ler o texto) e dica de solução. `RAISE NOTICE` é só informativo.
- **Erro desfaz tudo:** se a procedure levanta exceção, nada do que ela fez fica gravado (atomicidade). O teste confere isso contando as locações antes e depois.
- **`SELECT ... FOR UPDATE`:** trava a linha até o fim da transação. Evita a **condição de corrida** "dois atendentes conferem que a cópia está livre ao mesmo tempo". O índice único parcial continua como última defesa, e o bloco `EXCEPTION WHEN unique_violation` troca a mensagem técnica por uma amigável.
- **`INSERT ... RETURNING`:** devolve o id gerado pelo `SERIAL` sem precisar de outro `SELECT`.
- **`%ROWTYPE`:** variável com o formato de uma linha da tabela (usei no teste).
- **Separação de responsabilidades:** procedure grava a locação, trigger cuida da disponibilidade, função calcula a multa. Cada peça faz uma coisa e é testada sozinha.

### Para rodar hoje
```bash
./testes/rodar_testes.sh
psql -d locadora -f sql/07_procedures.sql     # veja os NOTICEs e a multa de exemplo
psql -d locadora -c "CALL sp_registrar_locacao(1, 4, 2)"   # erro amigável: cópia alugada
psql -d locadora -c "CALL sp_registrar_locacao(2, 2, 2)"   # erro: Bruno tem locação atrasada
```
Exercício (concorrência): abra dois terminais com `psql -d locadora`. No primeiro: `BEGIN; CALL sp_registrar_locacao(1, 1, 2);` (sem `COMMIT`). No segundo: `CALL sp_registrar_locacao(4, 1, 2);` — repare que ele fica esperando. Volte ao primeiro e dê `COMMIT;`. O que aparece no segundo? E se no primeiro você der `ROLLBACK;`?

### Perguntas de entrevista
1. **Por que colocar regra de negócio em procedure no banco, e não só na aplicação?**
   No banco a regra vale para qualquer sistema que grave dados (site, app, script de importação) e fica perto dos dados, o que permite travas como `FOR UPDATE` e transação atômica. O lado ruim é que lógica no banco é mais difícil de versionar e testar — por isso o projeto tem migrações numeradas e testes automáticos no CI. Muitas empresas equilibram: validações de integridade no banco, fluxo de tela na aplicação.

2. **Dois atendentes tentam alugar o mesmo DVD no mesmo segundo. O que acontece?**
   O primeiro `SELECT ... FOR UPDATE` trava a linha da cópia; o segundo fica esperando. Quando o primeiro faz `COMMIT`, o segundo continua, enxerga a locação nova e recebe "a cópia já está alugada". Se mesmo assim algo escapasse, o índice único parcial `uq_locacao_copia_em_aberto` recusaria o segundo `INSERT`, e a procedure transforma esse erro técnico numa mensagem amigável.

---

## 06/12/2026 — QA: teste de regressão (snapshot) das consultas

### O que mudou
- `sql/03_consultas.sql` era o único script **sem nenhum teste**. Agora ele tem um teste de regressão: `testes/rodar_testes.sh` roda o arquivo inteiro e compara a saída com `testes/esperado/03_consultas.out` usando `diff`. Se uma consulta mudar o resultado, a ordem das linhas ou o formato de um número, o teste falha e mostra exatamente a linha diferente.
- A consulta 3 (dias de atraso) usava `CURRENT_DATE`, então o resultado mudava todo dia. Troquei por uma variável do psql, `:data_ref`: se ninguém informar, continua sendo hoje; o teste fixa `DATE '2026-11-24'`.
- Para o snapshot não "piscar", toda consulta precisa de uma ordem garantida: a 3 ganhou desempate por `id_locacao` e a 6 (pendências) ganhou `ORDER BY`, que não tinha.
- O snapshot achou um detalhe na consulta 5: cliente sem pagamento aparecia com `0` e os outros com `33.00`. `COALESCE(SUM(p.valor), 0)` → `COALESCE(SUM(p.valor), 0.00)` deixa todos com duas casas.
- `ATUALIZAR_ESPERADO=1 ./testes/rodar_testes.sh` regrava a saída esperada quando a mudança for intencional.
- README: tabela de testes, explicação dos dois estilos de teste, estrutura de pastas e "Próximos passos".

### Por que
Os testes com `ASSERT` conferem regras pontuais, mas ninguém conferia as consultas de relatório — dava para quebrar um `JOIN` ou um `GROUP BY` e o CI continuaria verde. Escrever um `ASSERT` para cada célula seria trabalhoso; o snapshot testa tudo de uma vez e o arquivo `.out` ainda serve de documentação ("esta consulta devolve isto").

Conferi que o teste pega erro de verdade: troquei `ORDER BY total DESC` por `ASC` na consulta 7 e o script saiu com código 1 mostrando o diff; desfazendo, voltou a passar. Também conferi os números do `.out` na mão contra `02_dados.sql` (ex.: PIX = 13 + 13 + 11 + 18 = 55,00).

### Conceitos envolvidos
- **Teste de regressão / snapshot (golden file):** guarda a saída "aprovada" e compara as próximas execuções com ela. Regressão = algo que funcionava e parou de funcionar. É assim que o PostgreSQL testa a si mesmo (`pg_regress`, pastas `sql/` e `expected/`).
- **Teste determinístico:** dá o mesmo resultado em qualquer dia e máquina. Por isso: data fixa, `ORDER BY` completo (sem `ORDER BY` o banco pode devolver as linhas em qualquer ordem) e configurações fixas no script (`LC_MESSAGES=C` para o "(3 rows)" não virar "(3 linhas)", `PGCLIENTENCODING=UTF8`, `PGDATESTYLE=ISO`).
- **Variáveis do psql:** `-v nome=valor` na linha de comando, `\set` dentro do script, `:nome` para usar o valor e `:{?nome}` para saber se ela existe (com `\if`/`\else`/`\endif`).
- **`COALESCE` e tipos:** o resultado assume o tipo dos argumentos; `0` vira `numeric` sem casas, `0.00` mantém duas casas.
- **Código de saída:** `exit 1` faz o GitHub Actions marcar o job como falho. `diff -u` mostra as linhas com `-` (esperado) e `+` (obtido).

### Para rodar hoje
```bash
./testes/rodar_testes.sh                     # repare no bloco "testes de regressão"
less testes/esperado/03_consultas.out        # a "foto" aprovada das consultas
psql -d locadora_teste -f sql/03_consultas.sql                               # atraso até hoje
psql -d locadora_teste -v "data_ref=DATE '2026-11-24'" -f sql/03_consultas.sql  # atraso até 24/11
```
Exercício: na consulta 4, troque `LIMIT 5` por `LIMIT 3` e rode os testes. Leia o diff. Depois rode `ATUALIZAR_ESPERADO=1 ./testes/rodar_testes.sh`, veja `git diff testes/esperado/` e desfaça tudo com `git checkout sql/ testes/`.

### Perguntas de entrevista
1. **Qual a diferença entre um teste com `ASSERT` e um teste de snapshot? Quando usar cada um?**
   O `ASSERT` verifica uma regra específica ("a multa é 9,00") e diz claramente o que quebrou. O snapshot compara a saída inteira com uma versão aprovada: cobre muita coisa com pouco esforço e é ótimo para relatórios, mas não diz se o resultado está *certo*, só se *mudou* — por isso a primeira versão precisa ser conferida na mão e todo diff de regravação precisa ser revisado. Uso `ASSERT` para regras de negócio e snapshot para consultas de relatório.

2. **Seu teste passava ontem e falhou hoje sem ninguém mexer no código. O que pode ser?**
   Teste não determinístico: algo depende do ambiente, como a data de hoje (`CURRENT_DATE`), a ordem das linhas sem `ORDER BY`, o idioma ou a configuração do servidor. A solução é fixar essas entradas — aqui, a data de referência vem por variável e toda consulta tem `ORDER BY` com desempate.

---

## 08/12/2026 — Multa registrada na devolução

### O que mudou
- `sql/01_schema.sql`: a tabela `locacao` ganhou a coluna `valor_multa NUMERIC(8,2)` e duas restrições:
  - `ck_locacao_multa_valor`: a multa nunca é negativa;
  - `ck_locacao_multa_devolvida`: só existe multa em locação já devolvida (`valor_multa IS NULL OR data_devolucao IS NOT NULL`).
- `sql/07_procedures.sql`: `sp_registrar_devolucao` agora calcula a multa **antes** e grava a data de devolução e a multa **no mesmo `UPDATE`**.
- `sql/02_dados.sql`: as locações devolvidas dos dados de exemplo ganharam a multa (só a locação 2 do Bruno voltou atrasada: 1 dia × R$ 6,00 × 1,5 = R$ 9,00).
- `sql/04_views.sql`: `vw_resumo_clientes` ganhou `total_multas`, e o saldo devedor virou *locações + multas cobradas − pagamentos*. Também troquei `COALESCE(..., 0)` por `COALESCE(..., 0.00)` para todo mundo sair com duas casas (o Felipe aparecia com `0` e os outros com `9.00`).
- Testes novos: restrições da multa (`teste_01`), multa gravada = multa calculada nos dados (`teste_02`), soma de multas e saldo na view (`teste_04`), multa gravada pela procedure e que **não muda** quando a diária é reajustada (`teste_07`).

### Por que
Até ontem a multa só era *calculada* (`fn_calcular_multa`), nunca *guardada*. O problema: o cálculo usa a diária **atual** do filme. Se a locadora reajustasse o preço de Matrix amanhã, a multa de uma devolução da semana passada "mudaria" sozinha — e o relatório de quanto o cliente deve ficaria errado. Valor cobrado é um **fato histórico**: tem que ser gravado no momento em que aconteceu (igual ao preço num item de nota fiscal, que não muda quando o produto sobe de preço).

Conferi que os testes pegam o erro de verdade: troquei `valor_multa = p_multa` por `valor_multa = NULL` na procedure e o `teste_07` falhou na hora ("Devolução no prazo deveria gravar multa 0,00"); desfazendo, voltou a passar.

Escolhi uma **coluna** em `locacao` (e não uma tabela de multas) porque cada locação tem no máximo uma multa. Se um dia houver vários tipos de cobrança (dano no disco, perda), aí vale uma tabela `cobranca` própria.

### Conceitos envolvidos
- **Dado calculado × dado registrado (snapshot de valor):** cálculo serve para "quanto vai dar"; o que já foi cobrado precisa ser gravado. Isso é uma **desnormalização consciente**: o valor poderia ser recalculado, mas o recálculo daria outra resposta depois de um reajuste.
- **`NULL` com significado:** `NULL` = ainda não cobrada; `0.00` = cobrada e deu zero. São coisas diferentes, e o teste confere as duas.
- **`CHECK` envolvendo duas colunas:** `ck_locacao_multa_devolvida` amarra a multa à devolução. Se alguém "desfizer" uma devolução sem limpar a multa, o banco recusa.
- **Atomicidade:** data de devolução e multa no mesmo `UPDATE` — não existe um instante em que a locação está devolvida sem multa.
- **`DROP VIEW` + `CREATE VIEW`:** `CREATE OR REPLACE VIEW` só aceita colunas novas **no fim**; para colocar `total_multas` no meio, é preciso apagar e recriar.
- **`COALESCE` e `SUM` com `NULL`:** `SUM` ignora `NULL`; o `COALESCE` deixa explícito que multa não cobrada conta como zero.

### Para rodar hoje
```bash
./testes/rodar_testes.sh
psql -d locadora -f sql/07_procedures.sql          # veja a multa gravada no exemplo
psql -d locadora -c "SELECT id_locacao, data_prevista, data_devolucao, valor_multa FROM locacao ORDER BY 1"
psql -d locadora -c "SELECT nome, total_multas, total_pago, saldo_devedor FROM vw_resumo_clientes"
```
Exercício: dentro de `BEGIN; ... ROLLBACK;`, faça `UPDATE filme SET valor_diaria = 10 WHERE titulo = 'Matrix';` e compare `fn_calcular_multa(2)` com o `valor_multa` da locação 2. Qual dos dois o Bruno deve pagar? Por quê?

### Perguntas de entrevista
1. **Se a multa pode ser calculada a partir dos dados, por que gravar? Isso não é redundância?**
   É uma redundância de propósito. O cálculo depende da diária atual do filme, que pode mudar; o valor cobrado na devolução é um fato que não pode mudar depois. Por isso grava-se o valor no momento da transação — o mesmo motivo pelo qual um pedido guarda o preço do produto em vez de buscar o preço atual.

2. **Como você garante no banco que não existe multa para uma locação que ainda não voltou?**
   Com uma restrição `CHECK` que olha duas colunas: `valor_multa IS NULL OR data_devolucao IS NOT NULL`. Ela vale para qualquer `INSERT`/`UPDATE`, venha da procedure, de um script ou de outro sistema. Outra `CHECK` impede multa negativa, e o teste confere que cada uma recusa o caso errado pelo nome da constraint.

---

## 10/12/2026 — Procedure de pagamento (sem pagar a mais)

### O que mudou
- Novo script `sql/08_pagamentos.sql` com:
  - `fn_saldo_locacao(id_locacao)`: quanto falta pagar de uma locação = diárias (`valor_total`) + multa gravada (`valor_multa`) − soma dos pagamentos. Devolve `NULL` se a locação não existir.
  - `sp_registrar_pagamento(id_locacao, valor, forma, data, INOUT id_pagamento, INOUT saldo_restante)`: grava o pagamento só se o valor couber no saldo. Aceita pagamento parcial, padroniza a forma (`' pix '` vira `PIX`) e devolve o saldo que sobrou.
- Novo teste `testes/teste_08_pagamentos.sql`: saldo nos dados de exemplo (o Bruno deve R$ 9,00 de multa, o Felipe R$ 11,00), pagamento parcial e quitação, o limite exato (pagar o saldo passa, 1 centavo a mais não), cada entrada inválida com o SQLSTATE certo, a multa virando saldo depois da devolução e a soma dos saldos por locação batendo com `vw_resumo_clientes`.
- README: seção "Pagamentos", tabela de testes, estrutura e próximos passos.

### Por que
Desde a última etapa a multa fica gravada na locação, então dava para responder "quanto este cliente deve?". Faltava o outro lado: impedir que o caixa receba **mais** do que o devido. O `CHECK (valor > 0)` da tabela não ajuda, porque um `CHECK` só enxerga a linha que está sendo gravada; o devido depende da locação e dos pagamentos anteriores (outras linhas, outras tabelas). Regra que cruza tabelas fica numa procedure (ou numa trigger).

Conferi que o teste pega erro de verdade: troquei `IF p_valor > v_saldo` por `IF p_valor > v_saldo + 1` e o `teste_08` falhou no pagamento de R$ 10,01; desfazendo, passou. Também testei a concorrência com duas sessões do psql pagando os mesmos R$ 9,00 do Bruno ao mesmo tempo: a segunda esperou a primeira e recebeu "A locação 2 de Bruno Lima já está quitada." — no fim havia um pagamento só.

### Conceitos envolvidos
- **Limite do `CHECK`:** valida só a própria linha. Regras que dependem de outras linhas (saldo, soma, "já existe") precisam de procedure, trigger ou `UNIQUE`/`EXCLUDE`.
- **Condição de corrida (race condition) e `SELECT ... FOR UPDATE`:** sem trava, duas transações leem o mesmo saldo, as duas passam na conferência e a locadora recebe em dobro. A trava na linha da locação faz a segunda esperar; o saldo é lido **depois** da trava.
- **Função `STABLE` × `IMMUTABLE`:** `fn_saldo_locacao` lê tabelas, então não pode ser `IMMUTABLE` (o resultado muda quando entra um pagamento).
- **Subconsulta escalar com `COALESCE`:** `SUM` sem nenhuma linha devolve `NULL`, não zero; sem o `COALESCE`, uma locação sem pagamentos teria saldo `NULL`.
- **Precisão em parâmetro:** o PostgreSQL ignora a precisão (`NUMERIC(8,2)`) em parâmetros de função, então `1.005` chegaria inteiro e o `INSERT` arredondaria. A procedure confere `p_valor <> round(p_valor, 2)` e recusa.
- **Parâmetros `INOUT`:** a procedure devolve o id criado e o saldo restante. No psql passa-se `NULL` nesses lugares; dentro de PL/pgSQL, uma variável.

### Para rodar hoje
```bash
./testes/rodar_testes.sh
psql -d locadora -f sql/08_pagamentos.sql     # veja o pagamento parcial e a quitação do Bruno
psql -d locadora -c "SELECT id_locacao, fn_saldo_locacao(id_locacao) FROM locacao ORDER BY 1"
```
Exercício (concorrência, com dois terminais): no terminal A rode `BEGIN; CALL sp_registrar_pagamento(2, 9.00, 'PIX', CURRENT_DATE, NULL, NULL);` e **não** dê `COMMIT`. No terminal B rode o mesmo `CALL` com `'DINHEIRO'`: ele fica esperando. Dê `COMMIT` no A e veja a mensagem que aparece no B. Depois apague o `FOR UPDATE OF l` (numa cópia do banco!), repita e compare.

### Perguntas de entrevista
1. **Por que você não usou um `CHECK` para impedir pagar mais do que o devido?**
   Porque o `CHECK` só olha a linha que está sendo inserida. Para saber o saldo é preciso somar os pagamentos anteriores e ler a locação — outras linhas e outra tabela. Por isso a regra está numa procedure. A limitação é que um `INSERT` direto em `pagamento` ainda passa; o próximo passo é uma trigger que aplique a mesma regra a qualquer `INSERT`.

2. **Dois caixas registram o mesmo pagamento no mesmo segundo. O que acontece?**
   A procedure faz `SELECT ... FOR UPDATE` na locação antes de ler o saldo. O primeiro caixa trava a linha; o segundo espera até o primeiro terminar a transação, lê o saldo já atualizado (zero) e recebe "já está quitada". Sem a trava, os dois leriam o mesmo saldo e os dois pagamentos seriam gravados.
