-- =============================================================
-- Arquivo: testes/teste_08_pagamentos.sql
-- Descrição: testes do saldo e da procedure de pagamento
--            (08_pagamentos.sql)
--
-- O que é conferido:
--   * fn_saldo_locacao: diárias + multa gravada - pagamentos, nos
--     dados de exemplo e em casos montados aqui;
--   * pagamento parcial, pagamento que quita e o saldo devolvido
--     pela procedure (INOUT);
--   * os limites: pagar EXATAMENTE o saldo passa; 1 centavo a mais
--     não passa;
--   * cada regra recusando com o SQLSTATE e a mensagem certos;
--   * uma chamada recusada não grava nada;
--   * a soma dos saldos por cliente bate com vw_resumo_clientes.
--
-- Datas fixas (novembro/2026) para o resultado não depender do dia
-- em que o teste roda. Mesmo padrão dos outros testes:
-- BEGIN ... ROLLBACK e ASSERT.
--
-- Rodar (depois de 01 a 08):
--   psql -d locadora -v ON_ERROR_STOP=1 -f testes/teste_08_pagamentos.sql
-- =============================================================

\set QUIET on
BEGIN;

-- Executa um comando que DEVERIA falhar e confere o SQLSTATE e um
-- trecho da mensagem (mesma ideia de teste_07_procedures.sql)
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
            RETURN;
        END IF;
        RAISE EXCEPTION 'Comando "%" falhou de outro jeito: esperado % com "%", veio % "%"',
            p_sql, p_estado, p_trecho, v_estado, v_mensagem;
    END;
    RAISE EXCEPTION 'Comando deveria ter sido recusado (% "%"), mas passou: %',
        p_estado, p_trecho, p_sql;
END;
$$;

-- Atalho: quantos pagamentos uma locação tem
CREATE FUNCTION pg_temp.qtd_pagamentos(p_id_locacao INT)
RETURNS BIGINT
LANGUAGE sql
AS $$
    SELECT COUNT(*) FROM pagamento WHERE id_locacao = p_id_locacao;
$$;

SET client_min_messages = warning;

-- ---------- 1) Saldo nos dados de exemplo ----------
DO $$
BEGIN
    -- locação 1: 13,00 de diárias, sem multa, pagou 13,00
    ASSERT fn_saldo_locacao(1) = 0.00, 'Locação 1 deveria estar quitada';
    -- locação 2 (Bruno): 12,00 + 9,00 de multa - 12,00 pagos
    ASSERT fn_saldo_locacao(2) = 9.00, format('Locação 2 deveria dever a multa (9.00), veio %s', fn_saldo_locacao(2));
    -- locação 8 (Felipe): em aberto, 11,00 e nenhum pagamento
    ASSERT fn_saldo_locacao(8) = 11.00, 'Locação 8 deveria dever 11.00';
    -- locação que não existe: NULL (a função não inventa zero)
    ASSERT fn_saldo_locacao(999999) IS NULL, 'Locação inexistente deveria dar NULL';

    -- Nos dados de exemplo ninguém pagou a mais
    ASSERT NOT EXISTS (SELECT 1 FROM locacao WHERE fn_saldo_locacao(id_locacao) < 0),
        'Nenhuma locação dos dados de exemplo pode ter saldo negativo';
END $$;

-- ---------- Dados de teste (fictícios) ----------
INSERT INTO cliente (id_cliente, nome, cpf) VALUES
(9801, 'Teste Pagamento', '98000000001');

INSERT INTO filme (id_filme, titulo, ano_lancamento, duracao_min, classificacao, valor_diaria) VALUES
(9801, 'Filme Teste Pagamento', 2022, 95, 'L', 5.00);

INSERT INTO copia (id_copia, id_filme, midia) VALUES
(9801, 9801, 'DVD'),
(9802, 9801, 'DVD');

-- 9801: devolvida com 2 dias de atraso => 20,00 + multa 15,00 = 35,00
-- 9802: em aberto, 10,00 (multa ainda não cobrada)
INSERT INTO locacao (id_locacao, id_cliente, id_copia, data_locacao, data_prevista,
                     data_devolucao, valor_total, valor_multa) VALUES
(9801, 9801, 9801, DATE '2026-11-01', DATE '2026-11-05', DATE '2026-11-07', 20.00, 15.00),
(9802, 9801, 9802, DATE '2026-11-10', DATE '2026-11-12', NULL,              10.00, NULL);

-- ---------- 2) Pagamento parcial e quitação ----------
DO $$
DECLARE
    v_id    INT;
    v_saldo NUMERIC(8,2);
    v_pag   pagamento%ROWTYPE;
BEGIN
    ASSERT fn_saldo_locacao(9801) = 35.00, 'Saldo inicial deveria ser diárias + multa (35.00)';

    -- forma em minúsculas e com espaços: a procedure padroniza
    CALL sp_registrar_pagamento(9801, 20.00, ' pix ', DATE '2026-11-07', v_id, v_saldo);
    ASSERT v_id IS NOT NULL, 'A procedure deveria devolver o id do pagamento';
    ASSERT v_saldo = 15.00, format('Depois de pagar 20.00 deveriam faltar 15.00, veio %s', v_saldo);

    SELECT * INTO v_pag FROM pagamento WHERE id_pagamento = v_id;
    ASSERT v_pag.id_locacao = 9801 AND v_pag.valor = 20.00, 'Pagamento gravado errado';
    ASSERT v_pag.forma = 'PIX', format('A forma deveria ser gravada como PIX, veio "%s"', v_pag.forma);
    ASSERT v_pag.data_pagamento = DATE '2026-11-07', 'Data do pagamento gravada errado';

    -- Limite: pagar EXATAMENTE o saldo é aceito e quita a locação
    CALL sp_registrar_pagamento(9801, 15.00, 'DINHEIRO', DATE '2026-11-08', v_id, v_saldo);
    ASSERT v_saldo = 0.00, 'Pagando o saldo exato, a locação deveria ficar quitada';
    ASSERT fn_saldo_locacao(9801) = 0.00, 'fn_saldo_locacao deveria concordar com a procedure';
    ASSERT pg_temp.qtd_pagamentos(9801) = 2, 'Deveria haver 2 pagamentos na locação 9801';
END $$;

-- ---------- 3) Não deixa pagar mais do que o devido ----------
DO $$
BEGIN
    -- locação quitada não recebe mais nada
    PERFORM pg_temp.espera_erro($q$CALL sp_registrar_pagamento(9801, 0.01, 'PIX', DATE '2026-11-09')$q$,
        '23514', 'já está quitada');

    -- locação em aberto: deve 10,00; 1 centavo a mais é recusado...
    PERFORM pg_temp.espera_erro($q$CALL sp_registrar_pagamento(9802, 10.01, 'PIX', DATE '2026-11-10')$q$,
        '23514', 'maior que o saldo da locação 9802 (R$ 10.00)');
    -- ...e a multa futura ainda não conta (só depois da devolução)
    PERFORM pg_temp.espera_erro($q$CALL sp_registrar_pagamento(9802, 25.00, 'PIX', DATE '2026-11-10')$q$,
        '23514', 'maior que o saldo');

    ASSERT pg_temp.qtd_pagamentos(9802) = 0, 'Pagamentos recusados não podem ficar gravados';
    ASSERT pg_temp.qtd_pagamentos(9801) = 2, 'Pagamento recusado não pode ficar gravado';
END $$;

-- ---------- 4) Entradas inválidas ----------
DO $$
BEGIN
    -- valor (22023 = invalid_parameter_value)
    PERFORM pg_temp.espera_erro($q$CALL sp_registrar_pagamento(9802, 0, 'PIX', DATE '2026-11-10')$q$,     '22023', 'Valor inválido');
    PERFORM pg_temp.espera_erro($q$CALL sp_registrar_pagamento(9802, -5, 'PIX', DATE '2026-11-10')$q$,    '22023', 'Valor inválido');
    PERFORM pg_temp.espera_erro($q$CALL sp_registrar_pagamento(9802, NULL, 'PIX', DATE '2026-11-10')$q$,  '22023', 'Valor inválido');
    PERFORM pg_temp.espera_erro($q$CALL sp_registrar_pagamento(9802, 1.005, 'PIX', DATE '2026-11-10')$q$, '22023', 'mais de 2 casas decimais');

    -- forma
    PERFORM pg_temp.espera_erro($q$CALL sp_registrar_pagamento(9802, 5, 'CHEQUE', DATE '2026-11-10')$q$, '22023', 'Forma de pagamento inválida: CHEQUE');
    PERFORM pg_temp.espera_erro($q$CALL sp_registrar_pagamento(9802, 5, NULL, DATE '2026-11-10')$q$,     '22023', 'Forma de pagamento inválida');

    -- locação inexistente (P0002 = no_data_found)
    PERFORM pg_temp.espera_erro($q$CALL sp_registrar_pagamento(999999, 5, 'PIX')$q$, 'P0002', 'Locação 999999 não encontrada');

    -- pagamento antes da própria locação (locação 9802 é de 10/11)
    PERFORM pg_temp.espera_erro($q$CALL sp_registrar_pagamento(9802, 5, 'PIX', DATE '2026-11-09')$q$,
        '22023', 'Data de pagamento inválida');

    ASSERT pg_temp.qtd_pagamentos(9802) = 0, 'Nenhuma chamada inválida pode gravar pagamento';
END $$;

-- ---------- 5) Devolução com multa abre saldo novo ----------
DO $$
DECLARE
    v_id    INT;
    v_saldo NUMERIC(8,2);
    v_multa NUMERIC(8,2);
BEGIN
    -- paga as diárias na retirada
    CALL sp_registrar_pagamento(9802, 10.00, 'CREDITO', DATE '2026-11-10', v_id, v_saldo);
    ASSERT v_saldo = 0.00, 'Diárias pagas: saldo deveria zerar';

    -- devolve com 1 dia de atraso: multa 1 x 5,00 x 1,5 = 7,50
    CALL sp_registrar_devolucao(9802, DATE '2026-11-13', v_multa);
    ASSERT v_multa = 7.50, format('Multa deveria ser 7.50, veio %s', v_multa);
    ASSERT fn_saldo_locacao(9802) = 7.50, 'A multa gravada deveria virar saldo a pagar';

    CALL sp_registrar_pagamento(9802, 7.50, 'DEBITO', DATE '2026-11-13', v_id, v_saldo);
    ASSERT v_saldo = 0.00, 'Multa paga: locação deveria ficar quitada';
END $$;

-- ---------- 6) Saldo por locação bate com o resumo do cliente ----------
DO $$
BEGIN
    -- vw_resumo_clientes calcula o saldo por CLIENTE; somando o saldo
    -- de cada locação do cliente, o resultado tem que ser o mesmo.
    ASSERT NOT EXISTS (
        SELECT 1
          FROM vw_resumo_clientes r
          LEFT JOIN (SELECT id_cliente, SUM(fn_saldo_locacao(id_locacao)) AS soma
                       FROM locacao
                      GROUP BY id_cliente) s ON s.id_cliente = r.id_cliente
         WHERE COALESCE(s.soma, 0) <> r.saldo_devedor
    ), 'A soma de fn_saldo_locacao por cliente deveria bater com vw_resumo_clientes';
END $$;

ROLLBACK;

\echo 'OK: todos os testes de pagamento passaram.'
