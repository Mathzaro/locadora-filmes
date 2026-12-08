-- =============================================================
-- Arquivo: 07_procedures.sql
-- Descrição: procedures para registrar LOCAÇÃO e DEVOLUÇÃO
--
-- Até aqui, alugar um filme era um INSERT "cru" em locacao: quem
-- escrevia o comando precisava calcular o valor, conferir se o
-- cliente pode alugar e, se a cópia já estivesse alugada, recebia
-- um erro técnico do índice único, como:
--   duplicate key value violates unique constraint
--   "uq_locacao_copia_em_aberto"
--
-- As procedures juntam o processo inteiro em UM comando, com as
-- regras de negócio (fictícias) da locadora e mensagens de erro
-- que um atendente entende:
--
--   CALL sp_registrar_locacao(id_cliente, id_copia, dias);
--   CALL sp_registrar_devolucao(id_locacao);
--
-- Regras da locação:
--   * o cliente precisa existir e estar ativo;
--   * o cliente não pode ter locação ATRASADA em aberto
--     (primeiro devolve, depois aluga de novo);
--   * a cópia precisa existir e não pode estar alugada;
--   * prazo de 1 a 7 dias; valor = diária do filme x dias.
--
-- Regras da devolução:
--   * a locação precisa existir e não pode já ter sido devolvida;
--   * a data de devolução não pode ser antes da data da locação;
--   * a multa é calculada por fn_calcular_multa (05_funcoes.sql)
--     e GRAVADA em locacao.valor_multa junto com a data de
--     devolução: o valor cobrado fica registrado mesmo que a taxa
--     ou a diária do filme mudem depois.
--
-- A disponibilidade da cópia NÃO é atualizada aqui: quem faz isso
-- é a trigger de 06_triggers.sql. Cada peça faz uma coisa só.
--
-- Depende de: 01_schema, 05_funcoes e 06_triggers.
-- CREATE OR REPLACE permite rodar o script de novo sem erro.
-- =============================================================

-- Prazo máximo de uma locação, guardado em um lugar só
-- (mesma ideia de fn_taxa_multa em 05_funcoes.sql).
CREATE OR REPLACE FUNCTION fn_prazo_maximo_dias()
RETURNS INT
LANGUAGE sql
IMMUTABLE
AS $$
    SELECT 7;
$$;

-- -------------------------------------------------------------
-- 1) Registrar locação
--
-- Parâmetros:
--   p_id_cliente   -> quem está alugando
--   p_id_copia     -> o DVD/Blu-ray que sai da loja
--   p_dias         -> prazo combinado (1 a 7)
--   p_data_locacao -> padrão: hoje (informar uma data serve para
--                     lançar uma locação atrasada ou para testes)
--   p_id_locacao   -> INOUT: a procedure devolve o id criado
--
-- Por que PROCEDURE e não FUNCTION? Procedure é chamada com CALL
-- e representa uma AÇÃO (muda dados); função é usada dentro de
-- um SELECT e deve devolver um valor. Procedure também pode dar
-- COMMIT por dentro — aqui não damos, para que quem chama possa
-- juntar a locação e o pagamento na mesma transação.
-- -------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_registrar_locacao(
    p_id_cliente   INT,
    p_id_copia     INT,
    p_dias         INT,
    p_data_locacao DATE DEFAULT CURRENT_DATE,
    INOUT p_id_locacao INT DEFAULT NULL
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_cliente_nome   VARCHAR(100);
    v_cliente_ativo  BOOLEAN;
    v_atrasadas      INT;
    v_titulo         VARCHAR(150);
    v_valor_diaria   NUMERIC(6,2);
    v_prevista_atual DATE;
BEGIN
    -- ---------- prazo ----------
    IF p_dias IS NULL OR p_dias NOT BETWEEN 1 AND fn_prazo_maximo_dias() THEN
        -- USING ERRCODE: código de erro padrão (SQLSTATE), para que
        -- uma aplicação saiba o TIPO do erro sem ler o texto.
        -- HINT: dica de como resolver, mostrada junto com o erro.
        RAISE EXCEPTION 'Prazo inválido: % dia(s).', p_dias
            USING ERRCODE = 'invalid_parameter_value',
                  HINT    = format('O prazo deve ser de 1 a %s dias.', fn_prazo_maximo_dias());
    END IF;

    -- ---------- cliente ----------
    SELECT nome, ativo
      INTO v_cliente_nome, v_cliente_ativo
      FROM cliente
     WHERE id_cliente = p_id_cliente;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Cliente % não encontrado.', p_id_cliente
            USING ERRCODE = 'no_data_found';
    END IF;

    IF NOT v_cliente_ativo THEN
        RAISE EXCEPTION 'O cadastro de % está inativo.', v_cliente_nome
            USING ERRCODE = 'check_violation',
                  HINT    = 'Reative o cadastro antes de registrar a locação.';
    END IF;

    -- Locações em aberto cuja data prevista já passou
    SELECT COUNT(*)
      INTO v_atrasadas
      FROM locacao
     WHERE id_cliente = p_id_cliente
       AND data_devolucao IS NULL
       AND data_prevista < p_data_locacao;

    IF v_atrasadas > 0 THEN
        RAISE EXCEPTION '% tem % locação(ões) atrasada(s).', v_cliente_nome, v_atrasadas
            USING ERRCODE = 'check_violation',
                  HINT    = 'Registre a devolução das cópias atrasadas antes de alugar outra.';
    END IF;

    -- ---------- cópia ----------
    -- FOR UPDATE "tranca" a linha da cópia até o fim da transação.
    -- Se dois atendentes tentarem alugar a MESMA cópia ao mesmo
    -- tempo, o segundo espera o primeiro terminar e, em seguida,
    -- já enxerga a locação nova e recebe a mensagem amigável.
    -- (FOR UPDATE OF c: tranca só a cópia, não o filme.)
    SELECT f.titulo, f.valor_diaria
      INTO v_titulo, v_valor_diaria
      FROM copia c
      JOIN filme f ON f.id_filme = c.id_filme
     WHERE c.id_copia = p_id_copia
       FOR UPDATE OF c;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Cópia % não encontrada.', p_id_copia
            USING ERRCODE = 'no_data_found';
    END IF;

    -- A fonte da verdade é a tabela locacao (a coluna disponivel
    -- é só um "resumo" mantido pela trigger).
    SELECT data_prevista
      INTO v_prevista_atual
      FROM locacao
     WHERE id_copia = p_id_copia
       AND data_devolucao IS NULL;

    IF FOUND THEN
        RAISE EXCEPTION 'A cópia % de "%" já está alugada (devolução prevista para %).',
                        p_id_copia, v_titulo, to_char(v_prevista_atual, 'DD/MM/YYYY')
            USING ERRCODE = 'object_in_use',
                  HINT    = 'Escolha outra cópia em vw_filmes_disponiveis.';
    END IF;

    -- ---------- grava ----------
    -- RETURNING devolve o id gerado pelo SERIAL direto na variável
    INSERT INTO locacao (id_cliente, id_copia, data_locacao, data_prevista, valor_total)
    VALUES (p_id_cliente, p_id_copia, p_data_locacao,
            p_data_locacao + p_dias, v_valor_diaria * p_dias)
    RETURNING id_locacao INTO p_id_locacao;

    -- NOTICE: mensagem informativa (não é erro), aparece no psql
    RAISE NOTICE 'Locação % registrada: "%" para %, devolver até %. Valor: R$ %.',
        p_id_locacao, v_titulo, v_cliente_nome,
        to_char(p_data_locacao + p_dias, 'DD/MM/YYYY'), v_valor_diaria * p_dias;

EXCEPTION
    -- Última linha de defesa: se mesmo assim o índice único parcial
    -- barrar o INSERT, troca a mensagem técnica por uma amigável.
    -- (O bloco EXCEPTION só pega erros deste bloco; os RAISE acima
    -- têm outros códigos e passam direto pelo WHEN.)
    WHEN unique_violation THEN
        RAISE EXCEPTION 'A cópia % acabou de ser alugada por outro atendimento.', p_id_copia
            USING ERRCODE = 'object_in_use',
                  HINT    = 'Escolha outra cópia em vw_filmes_disponiveis.';
END;
$$;

-- -------------------------------------------------------------
-- 2) Registrar devolução
--
-- Parâmetros:
--   p_id_locacao     -> a locação que está sendo encerrada
--   p_data_devolucao -> padrão: hoje
--   p_multa          -> INOUT: a procedure devolve a multa (R$),
--                       a mesma que fica gravada em valor_multa
-- -------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_registrar_devolucao(
    p_id_locacao     INT,
    p_data_devolucao DATE DEFAULT CURRENT_DATE,
    INOUT p_multa    NUMERIC(8,2) DEFAULT NULL
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_data_locacao   DATE;
    v_ja_devolvida   DATE;
BEGIN
    -- FOR UPDATE: evita duas devoluções da mesma locação ao mesmo tempo
    SELECT data_locacao, data_devolucao
      INTO v_data_locacao, v_ja_devolvida
      FROM locacao
     WHERE id_locacao = p_id_locacao
       FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Locação % não encontrada.', p_id_locacao
            USING ERRCODE = 'no_data_found';
    END IF;

    IF v_ja_devolvida IS NOT NULL THEN
        RAISE EXCEPTION 'A locação % já foi devolvida em %.',
                        p_id_locacao, to_char(v_ja_devolvida, 'DD/MM/YYYY')
            USING ERRCODE = 'check_violation';
    END IF;

    -- O CHECK ck_locacao_devolucao também barraria, mas com uma
    -- mensagem técnica. Conferindo antes, o erro fica claro.
    IF p_data_devolucao IS NULL OR p_data_devolucao < v_data_locacao THEN
        RAISE EXCEPTION 'Data de devolução inválida: %.', p_data_devolucao
            USING ERRCODE = 'invalid_parameter_value',
                  HINT    = format('A devolução não pode ser antes da locação (%s).',
                                   to_char(v_data_locacao, 'DD/MM/YYYY'));
    END IF;

    -- Mesma regra de multa dos relatórios: uma função só.
    -- A locação ainda está em aberto, então informar a data de
    -- devolução como "data de referência" conta o atraso até ela.
    p_multa := fn_calcular_multa(p_id_locacao, p_data_devolucao);

    -- Grava a devolução e a multa no MESMO UPDATE: ou as duas
    -- informações ficam registradas, ou nenhuma (atomicidade).
    -- A trigger trg_locacao_disponibilidade libera a cópia sozinha.
    UPDATE locacao
       SET data_devolucao = p_data_devolucao,
           valor_multa    = p_multa
     WHERE id_locacao = p_id_locacao;

    IF p_multa > 0 THEN
        RAISE NOTICE 'Devolução da locação % registrada com atraso. Multa: R$ %.',
            p_id_locacao, p_multa;
    ELSE
        RAISE NOTICE 'Devolução da locação % registrada no prazo. Sem multa.', p_id_locacao;
    END IF;
END;
$$;

-- -------------------------------------------------------------
-- Exemplos de uso (dentro de transação desfeita no final,
-- para não alterar os dados de exemplo)
-- -------------------------------------------------------------
BEGIN;

-- Ana (cliente 1) aluga a cópia 1 ("Cidade de Deus") por 3 dias.
-- O NULL é o lugar do parâmetro INOUT: o psql mostra o id criado.
CALL sp_registrar_locacao(1, 1, 3, CURRENT_DATE, NULL);

-- A cópia ficou indisponível sozinha (trigger)
SELECT id_copia, disponivel FROM copia WHERE id_copia = 1;

-- Devolução 5 dias depois: 2 dias de atraso => mostra a multa
CALL sp_registrar_devolucao(currval('locacao_id_locacao_seq')::INT, CURRENT_DATE + 5, NULL);

-- A multa ficou gravada na própria locação
SELECT id_locacao, data_devolucao, valor_total, valor_multa
  FROM locacao
 WHERE id_locacao = currval('locacao_id_locacao_seq');

-- Tentar alugar uma cópia que já está alugada (cópia 4, locação 7)
-- daria o erro amigável abaixo (descomente para ver):
--   CALL sp_registrar_locacao(1, 4, 2);
--   ERROR:  A cópia 4 de "O Auto da Compadecida" já está alugada (devolução prevista para 20/11/2026).
--   HINT:  Escolha outra cópia em vw_filmes_disponiveis.

ROLLBACK;
