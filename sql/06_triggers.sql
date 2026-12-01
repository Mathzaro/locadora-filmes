-- =============================================================
-- Arquivo: 06_triggers.sql
-- Descrição: disponibilidade da cópia mantida automaticamente
--
-- Problema: a coluna copia.disponivel era atualizada "na mão"
-- (veja o UPDATE no fim de 02_dados.sql). Se alguém registrar uma
-- locação ou uma devolução e esquecer de atualizar a cópia, o
-- sistema mostra como livre um DVD que está na casa do cliente.
--
-- Solução em duas partes:
--   1) TRIGGER: toda vez que uma locação é criada, devolvida,
--      trocada de cópia ou apagada, o próprio banco recalcula a
--      disponibilidade da(s) cópia(s) envolvida(s);
--   2) ÍNDICE ÚNICO PARCIAL: a mesma cópia não pode ter duas
--      locações em aberto ao mesmo tempo (o banco recusa).
--
-- Regra usada pela trigger (uma frase só):
--   disponivel = "a cópia NÃO tem nenhuma locação em aberto"
--   (locação em aberto = data_devolucao IS NULL)
--
-- O script pode ser rodado de novo sem erro (OR REPLACE / IF EXISTS).
-- =============================================================

-- -------------------------------------------------------------
-- 1) Função auxiliar: recalcula a disponibilidade de UMA cópia.
--    Em vez de "marcar FALSE no INSERT e TRUE na devolução",
--    recalculamos a partir das locações. Assim funciona em
--    qualquer caso (insert, update, delete, correção de dados)
--    e não depende da ordem dos acontecimentos.
-- -------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_sincronizar_disponibilidade(p_id_copia INT)
RETURNS VOID
LANGUAGE sql
AS $$
    UPDATE copia c
       SET disponivel = NOT EXISTS (
               SELECT 1
                 FROM locacao l
                WHERE l.id_copia = c.id_copia
                  AND l.data_devolucao IS NULL
           )
     WHERE c.id_copia = p_id_copia;
$$;

-- -------------------------------------------------------------
-- 2) Função de trigger
--    Funções de trigger não recebem parâmetros: o PostgreSQL
--    entrega variáveis especiais:
--      TG_OP -> 'INSERT', 'UPDATE' ou 'DELETE'
--      NEW   -> a linha como ficou (INSERT/UPDATE)
--      OLD   -> a linha como era   (UPDATE/DELETE)
-- -------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_trg_locacao_disponibilidade()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    -- Cópia "nova" da linha: foi alugada ou devolvida agora
    IF TG_OP IN ('INSERT', 'UPDATE') THEN
        PERFORM fn_sincronizar_disponibilidade(NEW.id_copia);
    END IF;

    -- Cópia "antiga": a locação foi apagada ou trocou de cópia
    -- (ex.: o atendente registrou o DVD errado e corrigiu)
    IF TG_OP = 'DELETE'
       OR (TG_OP = 'UPDATE' AND OLD.id_copia <> NEW.id_copia) THEN
        PERFORM fn_sincronizar_disponibilidade(OLD.id_copia);
    END IF;

    -- Em trigger AFTER o valor de retorno é ignorado; NULL é o costume
    RETURN NULL;
END;
$$;

-- -------------------------------------------------------------
-- 3) A trigger em si
--    AFTER: roda depois que a linha já foi gravada (e passou nos
--    CHECKs), então o NOT EXISTS da função já enxerga a mudança.
--    UPDATE OF ...: só dispara se mudar a cópia ou a devolução;
--    alterar o valor_total, por exemplo, não mexe na cópia.
--    FOR EACH ROW: roda uma vez para cada linha afetada.
-- -------------------------------------------------------------
DROP TRIGGER IF EXISTS trg_locacao_disponibilidade ON locacao;

CREATE TRIGGER trg_locacao_disponibilidade
AFTER INSERT OR UPDATE OF id_copia, data_devolucao OR DELETE
ON locacao
FOR EACH ROW
EXECUTE FUNCTION fn_trg_locacao_disponibilidade();

-- -------------------------------------------------------------
-- 4) Índice único PARCIAL: só vale para as linhas do WHERE.
--    Uma cópia pode ter várias locações no histórico (devolvidas),
--    mas no máximo UMA em aberto. Diferente de um teste, isso
--    é garantido pelo banco mesmo com dois atendentes alugando
--    o mesmo DVD ao mesmo tempo.
-- -------------------------------------------------------------
DROP INDEX IF EXISTS uq_locacao_copia_em_aberto;

CREATE UNIQUE INDEX uq_locacao_copia_em_aberto
    ON locacao (id_copia)
    WHERE data_devolucao IS NULL;

-- -------------------------------------------------------------
-- 5) Acerta os dados que já existem (caso alguém tenha mexido
--    na coluna disponivel antes da trigger existir).
-- -------------------------------------------------------------
--    PERFORM (dentro de um bloco DO) chama a função para cada
--    cópia e descarta o resultado, que é vazio (VOID).
DO $$
BEGIN
    PERFORM fn_sincronizar_disponibilidade(id_copia) FROM copia;
END $$;

-- -------------------------------------------------------------
-- Exemplos de uso (dentro de transação desfeita no final,
-- para não alterar os dados de exemplo)
-- -------------------------------------------------------------
BEGIN;

-- Cópia 1 começa livre
SELECT id_copia, disponivel FROM copia WHERE id_copia = 1;

-- Nova locação: a cópia fica indisponível SEM nenhum UPDATE em copia
INSERT INTO locacao (id_cliente, id_copia, data_prevista, valor_total)
VALUES (1, 1, CURRENT_DATE + 2, 9.00);
SELECT id_copia, disponivel FROM copia WHERE id_copia = 1;

-- Devolução: a cópia volta a ficar disponível sozinha
UPDATE locacao SET data_devolucao = CURRENT_DATE
 WHERE id_copia = 1 AND data_devolucao IS NULL;
SELECT id_copia, disponivel FROM copia WHERE id_copia = 1;

ROLLBACK;
