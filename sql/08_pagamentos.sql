-- =============================================================
-- Arquivo: 08_pagamentos.sql
-- Descrição: saldo de uma locação e procedure de PAGAMENTO
--
-- Até aqui, pagar era um INSERT "cru" em pagamento. O CHECK
-- ck_pagamento_valor só garante que o valor é positivo: nada
-- impedia o atendente de digitar R$ 90,00 em vez de R$ 9,00 e
-- deixar o cliente com saldo NEGATIVO (a locadora "devendo" a ele).
--
-- Um CHECK não resolve, porque ele só enxerga a linha que está
-- sendo gravada; para saber o devido é preciso olhar OUTRAS
-- tabelas (locacao e os pagamentos anteriores). Por isso:
--
--   fn_saldo_locacao(id_locacao)
--       quanto ainda falta pagar de uma locação;
--
--   CALL sp_registrar_pagamento(id_locacao, valor, forma);
--       registra o pagamento aplicando as regras abaixo.
--
-- O que é "devido" numa locação:
--   valor_total (diárias) + valor_multa (gravada na devolução).
--   Locação em aberto ainda não tem multa (valor_multa IS NULL):
--   a multa só vira dívida quando a cópia volta (07_procedures.sql).
--
-- Regras do pagamento:
--   * valor maior que zero e com no máximo 2 casas decimais;
--   * forma: PIX, DINHEIRO, CREDITO ou DEBITO (aceita minúsculas);
--   * a locação precisa existir;
--   * a data do pagamento não pode ser antes da data da locação;
--   * locação já quitada não recebe pagamento;
--   * o valor não pode ser MAIOR que o saldo (sem troco/crédito).
--     Pagamento parcial é permitido.
--
-- Depende de: 01_schema (e da coluna valor_multa).
-- CREATE OR REPLACE permite rodar o script de novo sem erro.
-- =============================================================

-- -------------------------------------------------------------
-- 1) Saldo de uma locação
--
-- STABLE: lê tabelas, então o resultado pode mudar entre um
-- comando e outro (não é IMMUTABLE como fn_dias_atraso), mas é
-- o mesmo dentro de um mesmo comando.
--
-- Devolve NULL se a locação não existir (quem precisa de erro
-- claro, como a procedure abaixo, confere antes).
-- -------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_saldo_locacao(p_id_locacao INT)
RETURNS NUMERIC(8,2)
LANGUAGE sql
STABLE
AS $$
    SELECT l.valor_total
         + COALESCE(l.valor_multa, 0.00)
         -- subconsulta escalar: soma dos pagamentos desta locação
         -- (COALESCE porque SUM de nenhuma linha é NULL, não zero)
         - COALESCE((SELECT SUM(p.valor)
                       FROM pagamento p
                      WHERE p.id_locacao = l.id_locacao), 0.00)
      FROM locacao l
     WHERE l.id_locacao = p_id_locacao;
$$;

-- -------------------------------------------------------------
-- 2) Registrar pagamento
--
-- Parâmetros:
--   p_id_locacao     -> a locação que está sendo paga
--   p_valor          -> quanto o cliente está pagando agora
--   p_forma          -> PIX, DINHEIRO, CREDITO ou DEBITO
--   p_data_pagamento -> padrão: hoje
--   p_id_pagamento   -> INOUT: a procedure devolve o id criado
--   p_saldo_restante -> INOUT: quanto ainda falta depois deste
--                       pagamento (0.00 = quitada)
-- -------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_registrar_pagamento(
    p_id_locacao     INT,
    p_valor          NUMERIC,
    p_forma          TEXT,
    p_data_pagamento DATE DEFAULT CURRENT_DATE,
    INOUT p_id_pagamento   INT          DEFAULT NULL,
    INOUT p_saldo_restante NUMERIC(8,2) DEFAULT NULL
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_forma        TEXT;
    v_data_locacao DATE;
    v_cliente_nome VARCHAR(100);
    v_saldo        NUMERIC(8,2);
BEGIN
    -- ---------- valor ----------
    -- Parâmetro de função ignora a precisão do tipo (NUMERIC(8,2)
    -- aceitaria 10.005 sem reclamar e o INSERT arredondaria para
    -- 10.01). Por isso o parâmetro é NUMERIC e a conferência é aqui.
    IF p_valor IS NULL OR p_valor <= 0 THEN
        RAISE EXCEPTION 'Valor inválido: R$ %.', p_valor
            USING ERRCODE = 'invalid_parameter_value',
                  HINT    = 'O valor do pagamento precisa ser maior que zero.';
    END IF;

    IF p_valor <> round(p_valor, 2) THEN
        RAISE EXCEPTION 'Valor inválido: R$ % (mais de 2 casas decimais).', p_valor
            USING ERRCODE = 'invalid_parameter_value',
                  HINT    = 'Informe o valor em reais e centavos, ex.: 9.50.';
    END IF;

    -- ---------- forma ----------
    -- upper + btrim: ' pix' vira 'PIX' (o CHECK da tabela só aceita
    -- maiúsculas, mas o atendente não precisa se preocupar com isso)
    v_forma := upper(btrim(p_forma));

    IF v_forma IS NULL OR v_forma NOT IN ('PIX', 'DINHEIRO', 'CREDITO', 'DEBITO') THEN
        RAISE EXCEPTION 'Forma de pagamento inválida: %.', COALESCE(p_forma, 'NULL')
            USING ERRCODE = 'invalid_parameter_value',
                  HINT    = 'Use PIX, DINHEIRO, CREDITO ou DEBITO.';
    END IF;

    -- ---------- locação ----------
    -- FOR UPDATE OF l: tranca a locação até o fim da transação.
    -- Sem isso, dois caixas pagando a MESMA locação ao mesmo tempo
    -- leriam o mesmo saldo (ex.: R$ 9,00), os dois passariam na
    -- conferência e a locadora receberia R$ 18,00. Com a trava, o
    -- segundo espera o primeiro terminar e já enxerga o saldo novo.
    SELECT l.data_locacao, c.nome
      INTO v_data_locacao, v_cliente_nome
      FROM locacao l
      JOIN cliente c ON c.id_cliente = l.id_cliente
     WHERE l.id_locacao = p_id_locacao
       FOR UPDATE OF l;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Locação % não encontrada.', p_id_locacao
            USING ERRCODE = 'no_data_found';
    END IF;

    IF p_data_pagamento IS NULL OR p_data_pagamento < v_data_locacao THEN
        RAISE EXCEPTION 'Data de pagamento inválida: %.', p_data_pagamento
            USING ERRCODE = 'invalid_parameter_value',
                  HINT    = format('O pagamento não pode ser antes da locação (%s).',
                                   to_char(v_data_locacao, 'DD/MM/YYYY'));
    END IF;

    -- ---------- saldo ----------
    -- Lido DEPOIS da trava: assim o saldo está atualizado.
    v_saldo := fn_saldo_locacao(p_id_locacao);

    IF v_saldo <= 0 THEN
        RAISE EXCEPTION 'A locação % de % já está quitada.', p_id_locacao, v_cliente_nome
            USING ERRCODE = 'check_violation',
                  HINT    = 'Confira o saldo com fn_saldo_locacao antes de cobrar.';
    END IF;

    IF p_valor > v_saldo THEN
        RAISE EXCEPTION 'Pagamento de R$ % é maior que o saldo da locação % (R$ %).',
                        p_valor, p_id_locacao, v_saldo
            USING ERRCODE = 'check_violation',
                  HINT    = format('Cobre no máximo R$ %s.', v_saldo);
    END IF;

    -- ---------- grava ----------
    INSERT INTO pagamento (id_locacao, valor, forma, data_pagamento)
    VALUES (p_id_locacao, p_valor, v_forma, p_data_pagamento)
    RETURNING id_pagamento INTO p_id_pagamento;

    p_saldo_restante := v_saldo - p_valor;

    IF p_saldo_restante = 0 THEN
        RAISE NOTICE 'Pagamento % registrado: R$ % (%) de %. Locação % quitada.',
            p_id_pagamento, p_valor, v_forma, v_cliente_nome, p_id_locacao;
    ELSE
        RAISE NOTICE 'Pagamento % registrado: R$ % (%) de %. Ainda faltam R$ %.',
            p_id_pagamento, p_valor, v_forma, v_cliente_nome, p_saldo_restante;
    END IF;
END;
$$;

-- -------------------------------------------------------------
-- Exemplos de uso (dentro de transação desfeita no final,
-- para não alterar os dados de exemplo)
-- -------------------------------------------------------------

-- Locações com saldo em aberto (o que a locadora tem a receber)
SELECT l.id_locacao, c.nome, l.valor_total, l.valor_multa,
       fn_saldo_locacao(l.id_locacao) AS saldo
  FROM locacao l
  JOIN cliente c ON c.id_cliente = l.id_cliente
 WHERE fn_saldo_locacao(l.id_locacao) > 0
 ORDER BY l.id_locacao;

BEGIN;

-- Bruno pagou as diárias da locação 2, mas ainda deve a multa
-- de R$ 9,00. Ele paga R$ 5,00 agora (pagamento parcial)...
CALL sp_registrar_pagamento(2, 5.00, 'pix', DATE '2026-11-24', NULL, NULL);

-- ...e o resto depois: a locação fica quitada.
CALL sp_registrar_pagamento(2, 4.00, 'DINHEIRO', DATE '2026-11-25', NULL, NULL);

SELECT fn_saldo_locacao(2) AS saldo_locacao_2;

-- Mais um pagamento seria recusado (descomente para ver):
--   CALL sp_registrar_pagamento(2, 1.00, 'PIX');
--   ERROR:  A locação 2 de Bruno Lima já está quitada.

ROLLBACK;
