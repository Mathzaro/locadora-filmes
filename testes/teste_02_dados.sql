-- =============================================================
-- Arquivo: testes/teste_02_dados.sql
-- Descrição: testes de consistência dos dados de exemplo (02_dados.sql)
--
-- O schema impede dados inválidos LINHA A LINHA (CHECK, FK...),
-- mas algumas regras envolvem várias tabelas e o schema sozinho
-- não garante. Exemplo: "uma cópia com locação em aberto tem que
-- estar marcada como indisponível". Este teste confere essas regras
-- nos dados de exemplo — e vai continuar útil quando a trigger de
-- disponibilidade (próximo passo do projeto) for criada.
--
-- Só faz SELECT: não altera nada no banco.
--
-- Rodar (depois de 01 a 05; usa fn_calcular_multa):
--   psql -d locadora -v ON_ERROR_STOP=1 -f testes/teste_02_dados.sql
-- =============================================================

\set QUIET on

-- ---------- Quantidades carregadas ----------
DO $$
BEGIN
    ASSERT (SELECT COUNT(*) FROM genero)    = 8,  'Deveriam existir 8 gêneros';
    ASSERT (SELECT COUNT(*) FROM filme)     = 10, 'Deveriam existir 10 filmes';
    ASSERT (SELECT COUNT(*) FROM copia)     = 15, 'Deveriam existir 15 cópias';
    ASSERT (SELECT COUNT(*) FROM cliente)   = 6,  'Deveriam existir 6 clientes';
    ASSERT (SELECT COUNT(*) FROM locacao)   = 9,  'Deveriam existir 9 locações';
    ASSERT (SELECT COUNT(*) FROM pagamento) = 8,  'Deveriam existir 8 pagamentos';
END $$;

-- ---------- Regras entre tabelas ----------
DO $$
BEGIN
    -- Cópia com locação em aberto => indisponível
    ASSERT NOT EXISTS (
        SELECT 1
        FROM copia c
        JOIN locacao l ON l.id_copia = c.id_copia AND l.data_devolucao IS NULL
        WHERE c.disponivel
    ), 'Existe cópia com locação em aberto marcada como disponível';

    -- Cópia sem locação em aberto => disponível
    ASSERT NOT EXISTS (
        SELECT 1
        FROM copia c
        WHERE NOT c.disponivel
          AND NOT EXISTS (SELECT 1 FROM locacao l
                          WHERE l.id_copia = c.id_copia AND l.data_devolucao IS NULL)
    ), 'Existe cópia indisponível sem nenhuma locação em aberto';

    -- A mesma cópia física não pode estar com dois clientes ao mesmo tempo
    ASSERT NOT EXISTS (
        SELECT id_copia
        FROM locacao
        WHERE data_devolucao IS NULL
        GROUP BY id_copia
        HAVING COUNT(*) > 1
    ), 'Existe cópia com mais de uma locação em aberto';

    -- Todo filme do catálogo tem pelo menos uma cópia e um gênero
    ASSERT NOT EXISTS (
        SELECT 1 FROM filme f
        WHERE NOT EXISTS (SELECT 1 FROM copia c WHERE c.id_filme = f.id_filme)
    ), 'Existe filme sem nenhuma cópia';

    ASSERT NOT EXISTS (
        SELECT 1 FROM filme f
        WHERE NOT EXISTS (SELECT 1 FROM filme_genero fg WHERE fg.id_filme = f.id_filme)
    ), 'Existe filme sem gênero';

    -- Ninguém pagou mais do que o valor da locação
    -- (soma por locação em subconsulta, para não duplicar valores)
    ASSERT NOT EXISTS (
        SELECT 1
        FROM locacao l
        JOIN (SELECT id_locacao, SUM(valor) AS pago
                FROM pagamento GROUP BY id_locacao) p
          ON p.id_locacao = l.id_locacao
        WHERE p.pago > l.valor_total
    ), 'Existe locação com pagamento maior que o valor total';

    -- Pagamento não pode ser anterior à locação
    ASSERT NOT EXISTS (
        SELECT 1
        FROM pagamento p
        JOIN locacao l ON l.id_locacao = p.id_locacao
        WHERE p.data_pagamento < l.data_locacao
    ), 'Existe pagamento com data anterior à locação';

    -- Multa gravada nas locações devolvidas = regra de fn_calcular_multa
    -- (os dados de exemplo foram digitados à mão; aqui conferimos a conta)
    ASSERT NOT EXISTS (
        SELECT 1 FROM locacao
        WHERE data_devolucao IS NOT NULL
          AND valor_multa IS DISTINCT FROM fn_calcular_multa(id_locacao)
    ), 'Existe locação devolvida com multa gravada diferente da regra';

    -- Locação em aberto ainda não tem multa cobrada
    ASSERT NOT EXISTS (
        SELECT 1 FROM locacao
        WHERE data_devolucao IS NULL AND valor_multa IS NOT NULL
    ), 'Existe locação em aberto com multa registrada';

    -- Cliente não pode alugar antes de se cadastrar
    ASSERT NOT EXISTS (
        SELECT 1
        FROM locacao l
        JOIN cliente cl ON cl.id_cliente = l.id_cliente
        WHERE l.data_locacao < cl.data_cadastro
    ), 'Existe locação anterior ao cadastro do cliente';
END $$;

\echo 'OK: todos os testes dos dados de exemplo passaram.'
