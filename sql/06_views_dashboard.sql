-- =============================================================================
-- 06_views_dashboard.sql
-- Views prontas para o Python e o Power BI lerem, sem precisar repetir a lógica
-- das métricas do 05. Se uma regra mudar (por exemplo, a de atraso), mudo na
-- origem e todas as views acompanham.
--
-- Padrão que adotei em todas as views:
--  * Nomes curtos e iguais entre as views: total_pedidos, pedidos_atrasados e
--    pct_atrasados.
--  * Sem ORDER BY dentro da view: o MySQL costuma ignorá-lo e quem lê (Power BI
--    ou Python) ordena do lado dele.
--  * Sem filtro escondido, exceto onde uma decisão do diário manda (categoria).
--    O total de pedidos vem sempre ao lado do percentual, para o dashboard poder
--    filtrar grupos pequenos.
-- =============================================================================

USE olist;


-- -----------------------------------------------------------------------------
-- 1) vw_atraso_estado: atraso por estado do cliente (consulta do bloco 3 do 05)
-- Todos os 27 estados, inclusive os pequenos.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE VIEW vw_atraso_estado AS
SELECT
    c.customer_state AS estado,
    COUNT(*) AS total_pedidos,
    SUM(v.atrasado) AS pedidos_atrasados,
    ROUND(100 * SUM(v.atrasado) / COUNT(*), 2) AS pct_atrasados
FROM vw_entregas v
INNER JOIN customers c
    ON v.customer_id = c.customer_id
GROUP BY c.customer_state;


-- -----------------------------------------------------------------------------
-- 2) vw_atraso_mensal: atraso por mês da compra (consulta do bloco 7 do 05)
-- Agrupado pelo mês de order_purchase_timestamp (decisão 018). O mês vem como
-- texto no formato 2017-11.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE VIEW vw_atraso_mensal AS
SELECT
    DATE_FORMAT(order_purchase_timestamp, '%Y-%m') AS mes,
    COUNT(*) AS total_pedidos,
    SUM(atrasado) AS pedidos_atrasados,
    ROUND(100 * SUM(atrasado) / COUNT(*), 2) AS pct_atrasados
FROM vw_entregas
GROUP BY DATE_FORMAT(order_purchase_timestamp, '%Y-%m');


-- -----------------------------------------------------------------------------
-- 3) vw_nota_por_atraso: nota média de pedidos atrasados e no prazo (bloco 2)
-- Uma nota por pedido, que é a média das avaliações dele (decisão 015). Só entram
-- pedidos com avaliação. A coluna situacao é um rótulo para usar nos gráficos.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE VIEW vw_nota_por_atraso AS
WITH nota_por_pedido AS (
    SELECT
        o.order_id,
        v.atrasado,
        AVG(o.review_score) AS nota_pedido
    FROM vw_entregas v
    INNER JOIN order_reviews o
        ON v.order_id = o.order_id
    GROUP BY o.order_id, v.atrasado
)
SELECT
    atrasado,
    CASE WHEN atrasado = 1 THEN 'Atrasado' ELSE 'No prazo' END AS situacao,
    COUNT(*) AS total_pedidos,
    ROUND(AVG(nota_pedido), 2) AS nota_media
FROM nota_por_pedido
GROUP BY atrasado;


-- -----------------------------------------------------------------------------
-- 4) vw_atraso_categoria: atraso por categoria de produto (bloco 4 do 05)
-- Uma linha por par (pedido, categoria), para o pedido contar uma vez só em cada
-- categoria. Nome da categoria como na decisão 013: inglês quando há tradução,
-- português quando não há, e 'sem_categoria' para os produtos sem categoria.
-- Mantive aqui o corte de 100 pedidos por categoria (decisão 016).
-- A soma dos totais passa de 96.470, porque um pedido com categorias diferentes
-- entra em cada uma.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE VIEW vw_atraso_categoria AS
WITH pedido_categoria AS (
    SELECT DISTINCT
        v.order_id,
        v.atrasado,
        COALESCE(pt.product_category_name_english,
                 p.product_category_name,
                 'sem_categoria') AS categoria
    FROM vw_entregas v
    INNER JOIN order_items oi
        ON v.order_id = oi.order_id
    INNER JOIN products p
        ON oi.product_id = p.product_id
    LEFT JOIN product_category_translation pt
        ON p.product_category_name = pt.product_category_name
)
SELECT
    categoria,
    COUNT(*) AS total_pedidos,
    SUM(atrasado) AS pedidos_atrasados,
    ROUND(100 * SUM(atrasado) / COUNT(*), 2) AS pct_atrasados
FROM pedido_categoria
GROUP BY categoria
HAVING COUNT(*) >= 100;


-- -----------------------------------------------------------------------------
-- 5) vw_atraso_vendedor: atraso por vendedor (bloco 5 do 05)
-- Uma linha por vendedor, sem LIMIT, para o dashboard poder ordenar e filtrar.
-- Colunas extras para a análise de concentração:
--  * posicao: 1 é o vendedor com mais pedidos atrasados;
--  * pct_acumulado_atrasos: soma dos atrasos dos vendedores até essa posição,
--    como percentual do total. O total é a soma dos atrasos por vendedor, a mesma
--    base da consulta 5.3 (um pedido com vendedores diferentes conta em cada um).
-- O vendedor_id entra no ORDER BY da janela como desempate, para a ordem ser
-- sempre a mesma.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE VIEW vw_atraso_vendedor AS
WITH pedido_vendedor AS (
    SELECT DISTINCT
        v.order_id,
        oi.seller_id,
        v.atrasado
    FROM vw_entregas v
    INNER JOIN order_items oi
        ON v.order_id = oi.order_id
),
por_vendedor AS (
    SELECT
        seller_id AS vendedor_id,
        COUNT(*) AS total_pedidos,
        SUM(atrasado) AS pedidos_atrasados,
        ROUND(100 * SUM(atrasado) / COUNT(*), 2) AS pct_atrasados
    FROM pedido_vendedor
    GROUP BY seller_id
)
SELECT
    vendedor_id,
    total_pedidos,
    pedidos_atrasados,
    pct_atrasados,
    ROW_NUMBER() OVER (ORDER BY pedidos_atrasados DESC, vendedor_id) AS posicao,
    ROUND(100 * SUM(pedidos_atrasados) OVER (ORDER BY pedidos_atrasados DESC, vendedor_id)
          / SUM(pedidos_atrasados) OVER (), 2) AS pct_acumulado_atrasos
FROM por_vendedor;


-- -----------------------------------------------------------------------------
-- 6) vw_kpis_gerais: indicadores principais em uma linha só
-- Junta três resultados de uma linha cada: pedidos e atrasos (da vw_entregas),
-- notas médias (da vw_nota_por_atraso) e receita (soma de price dos itens,
-- decisão 017).
-- -----------------------------------------------------------------------------
CREATE OR REPLACE VIEW vw_kpis_gerais AS
SELECT
    p.total_pedidos,
    p.pedidos_atrasados,
    p.pct_atrasados,
    n.nota_media_no_prazo,
    n.nota_media_atrasados,
    r.receita_total,
    r.receita_atrasados,
    r.pct_receita_atrasados
FROM (
    SELECT
        COUNT(*) AS total_pedidos,
        SUM(atrasado) AS pedidos_atrasados,
        ROUND(100 * SUM(atrasado) / COUNT(*), 2) AS pct_atrasados
    FROM vw_entregas
) p
CROSS JOIN (
    SELECT
        MAX(CASE WHEN atrasado = 0 THEN nota_media END) AS nota_media_no_prazo,
        MAX(CASE WHEN atrasado = 1 THEN nota_media END) AS nota_media_atrasados
    FROM vw_nota_por_atraso
) n
CROSS JOIN (
    SELECT
        SUM(oi.price) AS receita_total,
        SUM(CASE WHEN v.atrasado = 1 THEN oi.price ELSE 0 END) AS receita_atrasados,
        ROUND(100 * SUM(CASE WHEN v.atrasado = 1 THEN oi.price ELSE 0 END)
              / SUM(oi.price), 2) AS pct_receita_atrasados
    FROM vw_entregas v
    INNER JOIN order_items oi
        ON v.order_id = oi.order_id
) r;


-- =============================================================================
-- Conferência das views (cada resultado deve bater com o do 05)
-- Resultado: todas as views bateram com os resultados do 05 (27 estados, 23
-- meses, notas 4,29 e 2,27, 24,61% acumulado na posição 20 dos vendedores e
-- 7,46% da receita em pedidos atrasados).
-- =============================================================================

-- vw_atraso_estado: 27 linhas, totais somando 96.470 e atrasados somando 6.534.
SELECT COUNT(*) AS estados, SUM(total_pedidos) AS total_pedidos,
       SUM(pedidos_atrasados) AS pedidos_atrasados
FROM vw_atraso_estado;

-- vw_atraso_mensal: 23 linhas, totais somando 96.470 e atrasados somando 6.534.
SELECT COUNT(*) AS meses, SUM(total_pedidos) AS total_pedidos,
       SUM(pedidos_atrasados) AS pedidos_atrasados
FROM vw_atraso_mensal;

-- vw_nota_por_atraso: 89.443 pedidos no prazo (4,29) e 6.381 atrasados (2,27).
SELECT * FROM vw_nota_por_atraso;

-- vw_atraso_categoria: as mesmas categorias do bloco 4.2 (audio no topo, com
-- 11,78%).
SELECT * FROM vw_atraso_categoria ORDER BY pct_atrasados DESC LIMIT 5;

-- vw_atraso_vendedor: os 20 primeiros somam 24,61% (pct_acumulado_atrasos na
-- posição 20) e o primeiro tem 172 atrasos.
SELECT * FROM vw_atraso_vendedor ORDER BY posicao LIMIT 20;

-- vw_kpis_gerais: 96.470 pedidos, 6.534 atrasados (6,77%), notas 4,29 e 2,27 e
-- 7,46% da receita em pedidos atrasados.
SELECT * FROM vw_kpis_gerais;
