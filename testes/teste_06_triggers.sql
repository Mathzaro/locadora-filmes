-- =============================================================
-- Arquivo: testes/teste_06_triggers.sql
-- Descrição: testes da trigger de disponibilidade e do índice
--            único parcial (06_triggers.sql)
--
-- Cada bloco faz uma operação em locacao e confere, com ASSERT,
-- como ficou a coluna copia.disponivel — sem nunca atualizar a
-- tabela copia "na mão". Se a trigger não existisse, os ASSERTs
-- falhariam.
--
-- Mesmo padrão dos outros testes: BEGIN ... ROLLBACK e ASSERT.
--
-- Rodar (depois de 01 a 06):
--   psql -d locadora -v ON_ERROR_STOP=1 -f testes/teste_06_triggers.sql
-- =============================================================

\set QUIET on
BEGIN;

-- Atalho para ler a disponibilidade de uma cópia
-- (pg_temp: função temporária, some quando a conexão fecha)
CREATE FUNCTION pg_temp.livre(p_id_copia INT)
RETURNS BOOLEAN
LANGUAGE sql
AS $$
    SELECT disponivel FROM copia WHERE id_copia = p_id_copia;
$$;

-- ---------- Dados de teste (fictícios) ----------
INSERT INTO cliente (id_cliente, nome, cpf) VALUES
(9301, 'Teste Trigger', '93000000001');

INSERT INTO filme (id_filme, titulo, ano_lancamento, duracao_min, classificacao, valor_diaria) VALUES
(9301, 'Filme Teste Trigger', 2022, 100, '12', 6.00);

-- Todas as cópias nascem disponíveis (DEFAULT TRUE)
INSERT INTO copia (id_copia, id_filme, midia) VALUES
(9301, 9301, 'DVD'),
(9302, 9301, 'DVD'),
(9303, 9301, 'BLU-RAY'),
(9304, 9301, 'BLU-RAY'),
(9305, 9301, 'DVD');

-- ---------- 1) Locar e devolver ----------
DO $$
BEGIN
    ASSERT pg_temp.livre(9301), 'Cópia nova deveria começar disponível';

    -- locação em aberto => cópia indisponível
    INSERT INTO locacao (id_locacao, id_cliente, id_copia, data_prevista, valor_total)
    VALUES (9301, 9301, 9301, CURRENT_DATE + 2, 12.00);
    ASSERT NOT pg_temp.livre(9301), 'Depois do INSERT a cópia deveria ficar indisponível';

    -- devolução => cópia disponível de novo
    UPDATE locacao SET data_devolucao = CURRENT_DATE WHERE id_locacao = 9301;
    ASSERT pg_temp.livre(9301), 'Depois da devolução a cópia deveria voltar a ficar disponível';

    -- devolução desfeita (correção de erro do atendente) => indisponível de novo
    UPDATE locacao SET data_devolucao = NULL WHERE id_locacao = 9301;
    ASSERT NOT pg_temp.livre(9301), 'Ao desfazer a devolução a cópia deveria voltar a ficar indisponível';

    -- devolve de vez para os próximos testes
    UPDATE locacao SET data_devolucao = CURRENT_DATE WHERE id_locacao = 9301;
END $$;

-- ---------- 2) Locação já devolvida (histórico) não prende a cópia ----------
DO $$
BEGIN
    INSERT INTO locacao (id_locacao, id_cliente, id_copia, data_locacao, data_prevista, data_devolucao, valor_total)
    VALUES (9302, 9301, 9302, CURRENT_DATE - 10, CURRENT_DATE - 8, CURRENT_DATE - 8, 12.00);
    ASSERT pg_temp.livre(9302), 'Locação inserida já devolvida não deveria deixar a cópia indisponível';
END $$;

-- ---------- 3) Trocar a cópia de uma locação em aberto ----------
DO $$
BEGIN
    INSERT INTO locacao (id_locacao, id_cliente, id_copia, data_prevista, valor_total)
    VALUES (9303, 9301, 9303, CURRENT_DATE + 1, 6.00);
    ASSERT NOT pg_temp.livre(9303), 'Cópia 9303 deveria estar indisponível';

    -- o atendente registrou o DVD errado e corrige para a cópia 9304
    UPDATE locacao SET id_copia = 9304 WHERE id_locacao = 9303;
    ASSERT pg_temp.livre(9303),     'A cópia antiga (9303) deveria ser liberada';
    ASSERT NOT pg_temp.livre(9304), 'A cópia nova (9304) deveria ficar indisponível';
END $$;

-- ---------- 4) Apagar uma locação em aberto libera a cópia ----------
DO $$
BEGIN
    DELETE FROM locacao WHERE id_locacao = 9303;
    ASSERT pg_temp.livre(9304), 'Ao apagar a locação a cópia deveria ser liberada';
END $$;

-- ---------- 5) Várias linhas no mesmo comando (FOR EACH ROW) ----------
DO $$
BEGIN
    INSERT INTO locacao (id_locacao, id_cliente, id_copia, data_prevista, valor_total) VALUES
    (9304, 9301, 9304, CURRENT_DATE + 2, 12.00),
    (9305, 9301, 9305, CURRENT_DATE + 2, 12.00);
    ASSERT NOT pg_temp.livre(9304) AND NOT pg_temp.livre(9305),
        'INSERT de várias linhas deveria deixar todas as cópias indisponíveis';

    UPDATE locacao SET data_devolucao = CURRENT_DATE WHERE id_locacao IN (9304, 9305);
    ASSERT pg_temp.livre(9304) AND pg_temp.livre(9305),
        'UPDATE de várias linhas deveria liberar todas as cópias';
END $$;

-- ---------- 6) A mesma cópia não pode ser alugada duas vezes ----------
DO $$
DECLARE
    v_constraint TEXT;
BEGIN
    INSERT INTO locacao (id_locacao, id_cliente, id_copia, data_prevista, valor_total)
    VALUES (9306, 9301, 9301, CURRENT_DATE + 2, 12.00);

    BEGIN
        -- segunda locação EM ABERTO da cópia 9301: tem que ser recusada
        INSERT INTO locacao (id_cliente, id_copia, data_prevista, valor_total)
        VALUES (9301, 9301, CURRENT_DATE + 3, 18.00);
        RAISE EXCEPTION 'Deveria recusar a segunda locação em aberto da mesma cópia';
    EXCEPTION WHEN unique_violation THEN
        GET STACKED DIAGNOSTICS v_constraint = CONSTRAINT_NAME;
        ASSERT v_constraint = 'uq_locacao_copia_em_aberto',
            'Recusada pela restrição errada: ' || v_constraint;
    END;

    -- já uma locação DEVOLVIDA da mesma cópia é só histórico: pode
    INSERT INTO locacao (id_cliente, id_copia, data_locacao, data_prevista, data_devolucao, valor_total)
    VALUES (9301, 9301, CURRENT_DATE - 20, CURRENT_DATE - 18, CURRENT_DATE - 18, 12.00);
    ASSERT NOT pg_temp.livre(9301), 'Histórico não deveria liberar uma cópia que continua alugada';
END $$;

-- ---------- 7) UPDATE OF: mudar outras colunas não dispara a trigger ----------
DO $$
BEGIN
    -- forçamos um valor "errado" de propósito, só para provar que a
    -- trigger não roda quando muda apenas o valor_total
    UPDATE copia SET disponivel = TRUE WHERE id_copia = 9301;
    UPDATE locacao SET valor_total = 15.00 WHERE id_locacao = 9306;
    ASSERT pg_temp.livre(9301), 'Mudar só o valor_total não deveria disparar a trigger';

    -- a função auxiliar conserta o dado na hora
    PERFORM fn_sincronizar_disponibilidade(9301);
    ASSERT NOT pg_temp.livre(9301), 'fn_sincronizar_disponibilidade deveria corrigir a cópia';
END $$;

-- ---------- 8) No fim, o banco inteiro continua coerente ----------
DO $$
BEGIN
    ASSERT NOT EXISTS (
        SELECT 1
        FROM copia c
        WHERE c.disponivel = EXISTS (SELECT 1 FROM locacao l
                                     WHERE l.id_copia = c.id_copia
                                       AND l.data_devolucao IS NULL)
    ), 'Existe cópia com disponibilidade diferente das locações em aberto';
END $$;

ROLLBACK;

\echo 'OK: todos os testes da trigger de disponibilidade passaram.'
