-- =============================================================
-- Arquivo: testes/teste_01_schema.sql
-- Descrição: testes das regras do schema (01_schema.sql)
--
-- O schema tem várias "travas" (CHECK, UNIQUE, NOT NULL, FOREIGN
-- KEY). Este teste prova que cada trava funciona:
--   * casos INVÁLIDOS precisam ser recusados pelo banco, e pela
--     restrição certa (conferimos o nome da constraint);
--   * casos VÁLIDOS no limite (ex.: ano 1888, e-mail NULL) precisam
--     ser aceitos — uma regra apertada demais também é um bug.
--
-- Mesmo padrão dos outros testes: BEGIN ... ROLLBACK e ASSERT.
--
-- Rodar (depois de 01 e 02):
--   psql -d locadora -v ON_ERROR_STOP=1 -f testes/teste_01_schema.sql
-- =============================================================

\set QUIET on
BEGIN;

-- -------------------------------------------------------------
-- Função auxiliar: executa um comando que DEVERIA falhar.
--   p_sql        -> comando SQL a executar
--   p_esperado   -> nome da constraint que deve barrar o comando
--                   (ou o SQLSTATE, para erros sem nome de constraint)
-- Se o comando passar sem erro, ou falhar pelo motivo errado,
-- a função levanta uma exceção e o teste para.
--
-- Fica em pg_temp (schema temporário da sessão): some sozinha
-- quando a conexão fecha e não "suja" o banco.
-- -------------------------------------------------------------
CREATE FUNCTION pg_temp.espera_erro(p_sql TEXT, p_esperado TEXT)
RETURNS VOID
LANGUAGE plpgsql
AS $$
DECLARE
    v_constraint TEXT;
    v_estado     TEXT;
BEGIN
    BEGIN
        -- EXECUTE roda um comando montado em texto (SQL dinâmico)
        EXECUTE p_sql;
    EXCEPTION WHEN OTHERS THEN
        -- GET STACKED DIAGNOSTICS lê os detalhes do erro capturado
        GET STACKED DIAGNOSTICS v_constraint = CONSTRAINT_NAME,
                                v_estado     = RETURNED_SQLSTATE;
        IF p_esperado IN (v_constraint, v_estado) THEN
            RETURN;  -- falhou pelo motivo certo: teste OK
        END IF;
        RAISE EXCEPTION 'Comando "%" falhou pelo motivo errado: esperado %, veio % / % (%)',
            p_sql, p_esperado, v_constraint, v_estado, SQLERRM;
    END;
    RAISE EXCEPTION 'Comando deveria ter sido recusado (%), mas passou: %', p_esperado, p_sql;
END;
$$;

-- ---------- Dados base para os testes (fictícios) ----------
INSERT INTO cliente (id_cliente, nome, cpf, email) VALUES
(9201, 'Teste Schema', '92000000001', 'teste.schema@exemplo.com');
INSERT INTO filme (id_filme, titulo, ano_lancamento, duracao_min, classificacao, valor_diaria) VALUES
(9201, 'Filme Teste Schema', 2020, 100, 'L', 5.00);
INSERT INTO genero (id_genero, nome) VALUES (9201, 'Gênero Teste');
INSERT INTO filme_genero (id_filme, id_genero) VALUES (9201, 9201);
INSERT INTO copia (id_copia, id_filme, midia) VALUES (9201, 9201, 'DVD');
INSERT INTO locacao (id_locacao, id_cliente, id_copia, data_locacao, data_prevista, valor_total) VALUES
(9201, 9201, 9201, DATE '2026-11-10', DATE '2026-11-12', 10.00);
INSERT INTO pagamento (id_pagamento, id_locacao, valor, forma) VALUES
(9201, 9201, 10.00, 'PIX');

-- ---------- cliente ----------
DO $$
BEGIN
    -- CPF precisa ter exatamente 11 dígitos numéricos
    PERFORM pg_temp.espera_erro($q$INSERT INTO cliente (nome, cpf) VALUES ('X', '1234567890A')$q$, 'ck_cliente_cpf');
    PERFORM pg_temp.espera_erro($q$INSERT INTO cliente (nome, cpf) VALUES ('X', '123.456.789')$q$, 'ck_cliente_cpf');
    PERFORM pg_temp.espera_erro($q$INSERT INTO cliente (nome, cpf) VALUES ('X', '1234567890')$q$,  'ck_cliente_cpf');

    -- CPF e e-mail são únicos
    PERFORM pg_temp.espera_erro($q$INSERT INTO cliente (nome, cpf) VALUES ('X', '92000000001')$q$, 'cliente_cpf_key');
    PERFORM pg_temp.espera_erro(
        $q$INSERT INTO cliente (nome, cpf, email) VALUES ('X', '92000000009', 'teste.schema@exemplo.com')$q$,
        'cliente_email_key');

    -- nome é obrigatório (NOT NULL não tem nome de constraint: conferimos o SQLSTATE 23502)
    PERFORM pg_temp.espera_erro($q$INSERT INTO cliente (nome, cpf) VALUES (NULL, '92000000008')$q$, '23502');
END $$;

DO $$
DECLARE
    r RECORD;
BEGIN
    -- e-mail é opcional: dois clientes sem e-mail não quebram o UNIQUE
    -- (no PostgreSQL, NULL nunca é igual a NULL)
    INSERT INTO cliente (id_cliente, nome, cpf) VALUES
    (9202, 'Teste Sem Email 1', '92000000002'),
    (9203, 'Teste Sem Email 2', '92000000003');

    -- valores padrão (DEFAULT) preenchidos pelo banco
    SELECT * INTO r FROM cliente WHERE id_cliente = 9202;
    ASSERT r.data_cadastro = CURRENT_DATE, 'data_cadastro deveria ter DEFAULT CURRENT_DATE';
    ASSERT r.ativo, 'Cliente novo deveria nascer ativo';
END $$;

-- ---------- filme ----------
DO $$
BEGIN
    PERFORM pg_temp.espera_erro(
        $q$INSERT INTO filme (titulo, ano_lancamento, duracao_min, classificacao, valor_diaria) VALUES ('X', 1887, 90, 'L', 5)$q$,
        'ck_filme_ano');
    PERFORM pg_temp.espera_erro(
        $q$INSERT INTO filme (titulo, ano_lancamento, duracao_min, classificacao, valor_diaria) VALUES ('X', 2101, 90, 'L', 5)$q$,
        'ck_filme_ano');
    PERFORM pg_temp.espera_erro(
        $q$INSERT INTO filme (titulo, ano_lancamento, duracao_min, classificacao, valor_diaria) VALUES ('X', 2020, 0, 'L', 5)$q$,
        'ck_filme_duracao');
    PERFORM pg_temp.espera_erro(
        $q$INSERT INTO filme (titulo, ano_lancamento, duracao_min, classificacao, valor_diaria) VALUES ('X', 2020, 90, '13', 5)$q$,
        'ck_filme_classif');
    PERFORM pg_temp.espera_erro(
        $q$INSERT INTO filme (titulo, ano_lancamento, duracao_min, classificacao, valor_diaria) VALUES ('X', 2020, 90, 'L', 0)$q$,
        'ck_filme_valor');

    -- limites que DEVEM ser aceitos (BETWEEN inclui as pontas)
    INSERT INTO filme (id_filme, titulo, ano_lancamento, duracao_min, classificacao, valor_diaria) VALUES
    (9202, 'Teste Ano Mínimo', 1888, 1, '18', 0.01),
    (9203, 'Teste Ano Máximo', 2100, 1, '10', 9999.99);
END $$;

-- ---------- genero e filme_genero ----------
DO $$
BEGIN
    PERFORM pg_temp.espera_erro($q$INSERT INTO genero (nome) VALUES ('Gênero Teste')$q$, 'genero_nome_key');

    -- o mesmo gênero não pode ser ligado duas vezes ao mesmo filme (chave primária composta)
    PERFORM pg_temp.espera_erro($q$INSERT INTO filme_genero VALUES (9201, 9201)$q$, 'filme_genero_pkey');

    -- chave estrangeira: não dá para ligar a um filme que não existe
    PERFORM pg_temp.espera_erro($q$INSERT INTO filme_genero VALUES (-1, 9201)$q$, 'filme_genero_id_filme_fkey');

    -- ON DELETE RESTRICT: não dá para apagar um gênero que está em uso
    PERFORM pg_temp.espera_erro($q$DELETE FROM genero WHERE id_genero = 9201$q$, 'filme_genero_id_genero_fkey');
END $$;

-- ---------- copia ----------
DO $$
BEGIN
    PERFORM pg_temp.espera_erro($q$INSERT INTO copia (id_filme, midia) VALUES (9201, 'VHS')$q$, 'ck_copia_midia');
    PERFORM pg_temp.espera_erro($q$INSERT INTO copia (id_filme, midia) VALUES (-1, 'DVD')$q$,   'copia_id_filme_fkey');

    -- (usa uma cópia nova: a 9201 já tem locação em aberto e, com a
    --  trigger de 06_triggers.sql, está corretamente indisponível)
    INSERT INTO copia (id_copia, id_filme, midia) VALUES (9202, 9201, 'BLU-RAY');
    ASSERT (SELECT disponivel FROM copia WHERE id_copia = 9202),
        'Cópia nova deveria nascer disponível (DEFAULT TRUE)';

    -- ON DELETE RESTRICT: filme com cópia não pode ser apagado
    PERFORM pg_temp.espera_erro($q$DELETE FROM filme WHERE id_filme = 9201$q$, 'copia_id_filme_fkey');
END $$;

-- ---------- locacao ----------
DO $$
BEGIN
    -- data prevista antes da data de locação
    PERFORM pg_temp.espera_erro(
        $q$INSERT INTO locacao (id_cliente, id_copia, data_locacao, data_prevista, valor_total)
           VALUES (9201, 9201, DATE '2026-11-10', DATE '2026-11-09', 5)$q$,
        'ck_locacao_prevista');

    -- devolução antes da locação
    PERFORM pg_temp.espera_erro(
        $q$UPDATE locacao SET data_devolucao = DATE '2026-11-09' WHERE id_locacao = 9201$q$,
        'ck_locacao_devolucao');

    PERFORM pg_temp.espera_erro(
        $q$INSERT INTO locacao (id_cliente, id_copia, data_prevista, valor_total) VALUES (9201, 9201, CURRENT_DATE, -1)$q$,
        'ck_locacao_valor');

    -- cópia 9202 (livre): a 9201 já está alugada e o índice único
    -- de 06_triggers.sql recusaria antes de checar a chave estrangeira
    PERFORM pg_temp.espera_erro(
        $q$INSERT INTO locacao (id_cliente, id_copia, data_prevista, valor_total) VALUES (-1, 9202, CURRENT_DATE, 5)$q$,
        'locacao_id_cliente_fkey');
    PERFORM pg_temp.espera_erro(
        $q$INSERT INTO locacao (id_cliente, id_copia, data_prevista, valor_total) VALUES (9201, -1, CURRENT_DATE, 5)$q$,
        'locacao_id_copia_fkey');

    -- ON DELETE RESTRICT: cliente com histórico de locação não pode ser apagado
    -- (o histórico é importante; o certo é marcar ativo = FALSE)
    PERFORM pg_temp.espera_erro($q$DELETE FROM cliente WHERE id_cliente = 9201$q$, 'locacao_id_cliente_fkey');

    -- multa negativa (a cópia 9202 está livre; data de devolução preenchida)
    PERFORM pg_temp.espera_erro(
        $q$INSERT INTO locacao (id_cliente, id_copia, data_locacao, data_prevista, data_devolucao, valor_total, valor_multa)
           VALUES (9201, 9202, DATE '2026-11-10', DATE '2026-11-11', DATE '2026-11-12', 5, -1)$q$,
        'ck_locacao_multa_valor');

    -- multa registrada numa locação que ainda não foi devolvida
    PERFORM pg_temp.espera_erro(
        $q$UPDATE locacao SET valor_multa = 3.00 WHERE id_locacao = 9201$q$,
        'ck_locacao_multa_devolvida');

    -- casos válidos no limite: devolver e prever para o mesmo dia da locação,
    -- valor zero e multa zero (devolveu no prazo)
    INSERT INTO locacao (id_locacao, id_cliente, id_copia, data_locacao, data_prevista, data_devolucao, valor_total, valor_multa)
    VALUES (9202, 9201, 9201, DATE '2026-11-10', DATE '2026-11-10', DATE '2026-11-10', 0, 0);

    -- desfazer uma devolução sem limpar a multa também é recusado:
    -- a multa só existe enquanto a devolução existe
    PERFORM pg_temp.espera_erro(
        $q$UPDATE locacao SET data_devolucao = NULL WHERE id_locacao = 9202$q$,
        'ck_locacao_multa_devolvida');
END $$;

-- ---------- pagamento ----------
DO $$
BEGIN
    PERFORM pg_temp.espera_erro($q$INSERT INTO pagamento (id_locacao, valor, forma) VALUES (9201, 0, 'PIX')$q$,    'ck_pagamento_valor');
    PERFORM pg_temp.espera_erro($q$INSERT INTO pagamento (id_locacao, valor, forma) VALUES (9201, 5, 'BOLETO')$q$, 'ck_pagamento_forma');
    -- a forma é case-sensitive: 'pix' minúsculo não é aceito
    PERFORM pg_temp.espera_erro($q$INSERT INTO pagamento (id_locacao, valor, forma) VALUES (9201, 5, 'pix')$q$,    'ck_pagamento_forma');
    PERFORM pg_temp.espera_erro($q$INSERT INTO pagamento (id_locacao, valor, forma) VALUES (-1, 5, 'PIX')$q$,      'pagamento_id_locacao_fkey');
END $$;

-- ---------- ON DELETE CASCADE ----------
DO $$
BEGIN
    -- apagar a locação apaga os pagamentos dela junto
    DELETE FROM locacao WHERE id_locacao = 9201;
    ASSERT NOT EXISTS (SELECT 1 FROM pagamento WHERE id_pagamento = 9201),
        'Pagamento deveria ter sido apagado junto com a locação (ON DELETE CASCADE)';

    -- apagar um filme (sem cópias) apaga as ligações dele com gêneros
    INSERT INTO filme_genero VALUES (9202, 9201);
    DELETE FROM filme WHERE id_filme = 9202;
    ASSERT NOT EXISTS (SELECT 1 FROM filme_genero WHERE id_filme = 9202),
        'filme_genero deveria ter sido apagado junto com o filme (ON DELETE CASCADE)';
    ASSERT EXISTS (SELECT 1 FROM genero WHERE id_genero = 9201),
        'O gênero em si não pode ser apagado junto com o filme';
END $$;

ROLLBACK;

\echo 'OK: todos os testes do schema passaram.'
