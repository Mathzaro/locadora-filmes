-- =============================================================
-- Arquivo: testes/teste_07_procedures.sql
-- Descrição: testes das procedures de locação e devolução
--            (07_procedures.sql)
--
-- O que é conferido:
--   * o caminho feliz: a locação é gravada com o valor e o prazo
--     certos, a cópia fica indisponível e a devolução calcula a
--     multa e libera a cópia;
--   * cada regra de negócio recusa o caso errado com o SQLSTATE
--     certo e uma mensagem que um atendente entende;
--   * os limites do prazo (1 e 7 dias passam; 0 e 8 não);
--   * uma chamada recusada não deixa nada gravado pela metade;
--   * a multa fica GRAVADA na locação (valor_multa) e não muda
--     depois, mesmo que a diária do filme seja reajustada.
--
-- Datas fixas (novembro/2026) para o resultado não depender do dia
-- em que o teste roda.
--
-- Mesmo padrão dos outros testes: BEGIN ... ROLLBACK e ASSERT.
--
-- Rodar (depois de 01 a 07):
--   psql -d locadora -v ON_ERROR_STOP=1 -f testes/teste_07_procedures.sql
-- =============================================================

\set QUIET on
BEGIN;

-- -------------------------------------------------------------
-- Função auxiliar: executa um CALL que DEVERIA falhar e confere
--   p_estado -> o SQLSTATE esperado (ex.: '55006' = object_in_use)
--   p_trecho -> um pedaço da mensagem que precisa aparecer
-- (parecida com a de teste_01_schema.sql, mas olhando a mensagem,
-- que aqui é parte do requisito: ela precisa ser amigável)
-- -------------------------------------------------------------
CREATE FUNCTION pg_temp.espera_erro(p_sql TEXT, p_estado TEXT, p_trecho TEXT)
RETURNS VOID
LANGUAGE plpgsql
AS $$
DECLARE
    v_estado   TEXT;
    v_mensagem TEXT;
BEGIN
    BEGIN
        EXECUTE p_sql;
    EXCEPTION WHEN OTHERS THEN
        GET STACKED DIAGNOSTICS v_estado   = RETURNED_SQLSTATE,
                                v_mensagem = MESSAGE_TEXT;
        IF v_estado = p_estado AND position(p_trecho IN v_mensagem) > 0 THEN
            RETURN;  -- recusado pelo motivo certo, com a mensagem certa
        END IF;
        RAISE EXCEPTION 'Comando "%" falhou de outro jeito: esperado % com "%", veio % "%"',
            p_sql, p_estado, p_trecho, v_estado, v_mensagem;
    END;
    RAISE EXCEPTION 'Comando deveria ter sido recusado (% "%"), mas passou: %',
        p_estado, p_trecho, p_sql;
END;
$$;

-- Atalho para ler a disponibilidade de uma cópia
CREATE FUNCTION pg_temp.livre(p_id_copia INT)
RETURNS BOOLEAN
LANGUAGE sql
AS $$
    SELECT disponivel FROM copia WHERE id_copia = p_id_copia;
$$;

-- As mensagens de sucesso (NOTICE) não interessam no teste
SET client_min_messages = warning;

-- ---------- Dados de teste (fictícios) ----------
INSERT INTO cliente (id_cliente, nome, cpf, ativo) VALUES
(9701, 'Teste Procedure',  '97000000001', TRUE),
(9702, 'Teste Inativo',    '97000000002', FALSE),
(9703, 'Teste Atrasado',   '97000000003', TRUE);

INSERT INTO filme (id_filme, titulo, ano_lancamento, duracao_min, classificacao, valor_diaria) VALUES
(9701, 'Filme Teste Procedure', 2021, 100, 'L', 4.00);

INSERT INTO copia (id_copia, id_filme, midia) VALUES
(9701, 9701, 'DVD'),
(9702, 9701, 'DVD'),
(9703, 9701, 'BLU-RAY'),
(9704, 9701, 'BLU-RAY'),
(9705, 9701, 'DVD');

-- Cliente 9703 está com a cópia 9705 desde 01/11, prevista para 03/11
INSERT INTO locacao (id_locacao, id_cliente, id_copia, data_locacao, data_prevista, valor_total) VALUES
(9701, 9703, 9705, DATE '2026-11-01', DATE '2026-11-03', 8.00);

-- ---------- 1) Locação: caminho feliz ----------
DO $$
DECLARE
    v_id  INT;
    v_loc locacao%ROWTYPE;  -- variável com o formato de uma linha de locacao
BEGIN
    ASSERT pg_temp.livre(9701), 'A cópia 9701 deveria começar disponível';

    -- O último parâmetro é INOUT: a procedure escreve o id em v_id
    CALL sp_registrar_locacao(9701, 9701, 3, DATE '2026-11-10', v_id);
    ASSERT v_id IS NOT NULL, 'A procedure deveria devolver o id da locação';

    SELECT * INTO v_loc FROM locacao WHERE id_locacao = v_id;
    ASSERT v_loc.id_cliente = 9701 AND v_loc.id_copia = 9701,
        'Cliente ou cópia gravados errado';
    ASSERT v_loc.data_locacao  = DATE '2026-11-10', 'Data da locação errada';
    ASSERT v_loc.data_prevista = DATE '2026-11-13', 'Data prevista deveria ser locação + 3 dias';
    ASSERT v_loc.data_devolucao IS NULL,            'Locação nova não pode nascer devolvida';
    ASSERT v_loc.valor_total = 12.00,               'Valor deveria ser 3 dias x R$ 4,00';

    -- quem cuida da cópia é a trigger; a procedure só grava a locação
    ASSERT NOT pg_temp.livre(9701), 'A cópia alugada deveria ficar indisponível';
END $$;

-- ---------- 2) Limites do prazo ----------
DO $$
DECLARE
    v_id INT;
BEGIN
    -- 1 e 7 dias são os limites ACEITOS
    CALL sp_registrar_locacao(9701, 9702, 1, DATE '2026-11-10', v_id);
    ASSERT (SELECT valor_total FROM locacao WHERE id_locacao = v_id) = 4.00, 'Prazo de 1 dia deveria valer R$ 4,00';

    CALL sp_registrar_locacao(9701, 9703, 7, DATE '2026-11-10', v_id);
    ASSERT (SELECT data_prevista FROM locacao WHERE id_locacao = v_id) = DATE '2026-11-17',
        'Prazo de 7 dias deveria terminar em 17/11';

    -- 0, 8, negativo e NULL são recusados (22023 = invalid_parameter_value)
    PERFORM pg_temp.espera_erro($q$CALL sp_registrar_locacao(9701, 9704, 0, DATE '2026-11-10')$q$,    '22023', 'Prazo inválido');
    PERFORM pg_temp.espera_erro($q$CALL sp_registrar_locacao(9701, 9704, 8, DATE '2026-11-10')$q$,    '22023', 'Prazo inválido');
    PERFORM pg_temp.espera_erro($q$CALL sp_registrar_locacao(9701, 9704, -2, DATE '2026-11-10')$q$,   '22023', 'Prazo inválido');
    PERFORM pg_temp.espera_erro($q$CALL sp_registrar_locacao(9701, 9704, NULL, DATE '2026-11-10')$q$, '22023', 'Prazo inválido');
END $$;

-- ---------- 3) Cópia já alugada: mensagem amigável ----------
DO $$
BEGIN
    -- 55006 = object_in_use. A mensagem diz o filme e quando volta,
    -- em vez do erro técnico do índice uq_locacao_copia_em_aberto.
    PERFORM pg_temp.espera_erro(
        $q$CALL sp_registrar_locacao(9701, 9701, 2, DATE '2026-11-11')$q$,
        '55006', 'A cópia 9701 de "Filme Teste Procedure" já está alugada (devolução prevista para 13/11/2026)');
END $$;

-- ---------- 4) Cliente e cópia inválidos ----------
DO $$
BEGIN
    -- P0002 = no_data_found
    PERFORM pg_temp.espera_erro($q$CALL sp_registrar_locacao(999999, 9704, 2, DATE '2026-11-10')$q$, 'P0002', 'Cliente 999999 não encontrado');
    PERFORM pg_temp.espera_erro($q$CALL sp_registrar_locacao(9701, 999999, 2, DATE '2026-11-10')$q$, 'P0002', 'Cópia 999999 não encontrada');

    -- 23514 = check_violation (regra de negócio violada)
    PERFORM pg_temp.espera_erro($q$CALL sp_registrar_locacao(9702, 9704, 2, DATE '2026-11-10')$q$, '23514', 'Teste Inativo está inativo');
END $$;

-- ---------- 5) Cliente com locação atrasada ----------
DO $$
DECLARE
    v_id INT;
BEGIN
    -- Em 10/11 a locação 9701 (prevista para 03/11) está atrasada
    PERFORM pg_temp.espera_erro(
        $q$CALL sp_registrar_locacao(9703, 9704, 2, DATE '2026-11-10')$q$,
        '23514', 'Teste Atrasado tem 1 locação(ões) atrasada(s)');

    -- Em 02/11 ela ainda estava no prazo: ter locação em aberto NÃO
    -- impede alugar outra; só o atraso impede.
    CALL sp_registrar_locacao(9703, 9704, 2, DATE '2026-11-02', v_id);
    ASSERT v_id IS NOT NULL, 'Locação em aberto dentro do prazo não deveria bloquear o cliente';
END $$;

-- ---------- 6) Chamada recusada não grava nada ----------
DO $$
DECLARE
    v_antes  INT;
    v_depois INT;
BEGIN
    SELECT COUNT(*) INTO v_antes FROM locacao;
    PERFORM pg_temp.espera_erro($q$CALL sp_registrar_locacao(9702, 9704, 2, DATE '2026-11-10')$q$, '23514', 'inativo');
    PERFORM pg_temp.espera_erro($q$CALL sp_registrar_locacao(9701, 9701, 2, DATE '2026-11-10')$q$, '55006', 'já está alugada');
    SELECT COUNT(*) INTO v_depois FROM locacao;
    ASSERT v_antes = v_depois, 'Uma chamada recusada não pode deixar locação gravada';
END $$;

-- ---------- 7) Devolução no prazo ----------
DO $$
DECLARE
    v_id    INT;
    v_multa NUMERIC(8,2);
BEGIN
    SELECT id_locacao INTO v_id FROM locacao WHERE id_copia = 9701 AND data_devolucao IS NULL;

    -- prevista para 13/11, devolvida em 12/11 (antes do prazo)
    CALL sp_registrar_devolucao(v_id, DATE '2026-11-12', v_multa);

    ASSERT v_multa = 0, 'Devolução antes do prazo não tem multa';
    ASSERT (SELECT valor_multa FROM locacao WHERE id_locacao = v_id) = 0.00,
        'Devolução no prazo deveria gravar multa 0,00 (e não NULL)';
    ASSERT (SELECT data_devolucao FROM locacao WHERE id_locacao = v_id) = DATE '2026-11-12',
        'Data de devolução não foi gravada';
    ASSERT pg_temp.livre(9701), 'Depois da devolução a cópia deveria ficar disponível';
END $$;

-- ---------- 8) Devolução com atraso ----------
DO $$
DECLARE
    v_multa NUMERIC(8,2);
    v_id    INT;
BEGIN
    -- locação 9701: prevista para 03/11, devolvida em 08/11
    -- 5 dias x R$ 4,00 x 1,5 = R$ 30,00
    CALL sp_registrar_devolucao(9701, DATE '2026-11-08', v_multa);
    ASSERT v_multa = 30.00, format('Multa deveria ser 30.00, veio %s', v_multa);
    ASSERT v_multa = fn_calcular_multa(9701), 'A procedure deveria usar a mesma regra de fn_calcular_multa';
    ASSERT (SELECT valor_multa FROM locacao WHERE id_locacao = 9701) = 30.00,
        'A multa devolvida pela procedure deveria ficar gravada em valor_multa';
    ASSERT pg_temp.livre(9705), 'A cópia 9705 deveria ficar disponível';

    -- o cliente 9703 também está com a cópia 9704 (bloco 5, prevista
    -- para 04/11); devolvidas as duas, ele pode alugar de novo
    -- (o CALL não aceita subconsulta como argumento: guardamos o id antes)
    SELECT id_locacao INTO v_id FROM locacao WHERE id_copia = 9704 AND data_devolucao IS NULL;
    -- Dentro de PL/pgSQL, o parâmetro INOUT precisa de uma variável
    -- para receber o valor (no psql, basta passar NULL).
    CALL sp_registrar_devolucao(v_id, DATE '2026-11-08', v_multa);
    CALL sp_registrar_locacao(9703, 9705, 2, DATE '2026-11-10', v_id);
    ASSERT NOT pg_temp.livre(9705), 'O cliente regularizado deveria conseguir alugar';
END $$;

-- ---------- 9) Devoluções inválidas ----------
DO $$
BEGIN
    PERFORM pg_temp.espera_erro($q$CALL sp_registrar_devolucao(999999)$q$, 'P0002', 'Locação 999999 não encontrada');

    -- a locação 9701 já voltou no bloco anterior
    PERFORM pg_temp.espera_erro($q$CALL sp_registrar_devolucao(9701, DATE '2026-11-20')$q$,
        '23514', 'A locação 9701 já foi devolvida em 08/11/2026');

    -- devolução antes da própria locação
    PERFORM pg_temp.espera_erro(
        format('CALL sp_registrar_devolucao(%s, DATE %L)',
               (SELECT id_locacao FROM locacao WHERE id_copia = 9705 AND data_devolucao IS NULL),
               '2026-11-09'),
        '22023', 'Data de devolução inválida');
END $$;

-- ---------- 10) A multa gravada não muda depois ----------
DO $$
BEGIN
    -- a tentativa recusada do bloco 9 (devolver de novo) não mexeu na multa
    ASSERT (SELECT valor_multa FROM locacao WHERE id_locacao = 9701) = 30.00,
        'Uma devolução recusada não pode alterar a multa já gravada';

    -- Reajuste da diária: R$ 4,00 -> R$ 6,00. O CÁLCULO muda
    -- (5 dias x 6,00 x 1,5 = 45,00), mas o valor COBRADO na
    -- devolução continua 30,00 — é por isso que a multa é gravada.
    UPDATE filme SET valor_diaria = 6.00 WHERE id_filme = 9701;
    ASSERT fn_calcular_multa(9701) = 45.00, 'Depois do reajuste o cálculo deveria dar 45.00';
    ASSERT (SELECT valor_multa FROM locacao WHERE id_locacao = 9701) = 30.00,
        'O reajuste da diária não pode mudar a multa já cobrada';
END $$;

ROLLBACK;

\echo 'OK: todos os testes das procedures de locação e devolução passaram.'
