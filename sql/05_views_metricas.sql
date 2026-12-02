-- =============================================================================
-- 05_views_metricas.sql
-- Views com as métricas de entrega. A ideia é calcular o atraso uma vez só,
-- aqui, e deixar o Python e o Power BI lerem o resultado pronto, sem cada um
-- reescrever a regra.
-- =============================================================================

USE olist;


-- -----------------------------------------------------------------------------
-- 1) vw_entregas: atraso de cada pedido entregue
--
-- Regras (decisão 012): só entram pedidos com order_status = 'delivered' e com
-- order_delivered_customer_date preenchida. Sem a data de entrega não dá para
-- calcular atraso.
--
-- dias_diferenca = DATEDIFF(entrega, estimada)
--   > 0  entregue depois da estimativa (atraso)
--   = 0  entregue no dia estimado
--   < 0  entregue antes da estimativa
--
-- Regra de atraso: atrasado = 1 só quando dias_diferenca > 0.
-- A data estimada vem sempre com hora 00:00:00, e o DATEDIFF ignora a hora e
-- compara dias de calendário. Uma entrega às 15h do dia estimado dá 0 e conta
-- como no prazo, porque o cliente foi prometido "até aquele dia". Se eu
-- comparasse os horários direto, essa entrega seria marcada como atrasada.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE VIEW vw_entregas AS
SELECT
    order_id,
    customer_id,
    order_purchase_timestamp,
    order_delivered_customer_date,
    order_estimated_delivery_date,
    DATEDIFF(order_delivered_customer_date, order_estimated_delivery_date) AS dias_diferenca,
    CASE
        WHEN DATEDIFF(order_delivered_customer_date, order_estimated_delivery_date) > 0 THEN 1
        ELSE 0
    END AS atrasado
FROM orders
WHERE order_status = 'delivered'
  AND order_delivered_customer_date IS NOT NULL;


-- -----------------------------------------------------------------------------
-- Conferência da vw_entregas
--
-- a) Total de linhas. Esperado: 96.470 (96.478 pedidos delivered menos os 8 sem
--    data de entrega).
-- Resultado: 96.470 linhas, igual ao esperado.
-- -----------------------------------------------------------------------------
SELECT COUNT(*) AS total_pedidos
FROM vw_entregas;


-- b) Quantos atrasaram e a proporção.
-- Resultado: 6.534 pedidos atrasados de 96.470, ou 6,77%. Ou seja, 93,23% das
-- entregas chegaram no prazo ou antes.
-- -----------------------------------------------------------------------------
SELECT
    SUM(atrasado) AS pedidos_atrasados,
    COUNT(*) AS total_pedidos,
    ROUND(100 * SUM(atrasado) / COUNT(*), 2) AS pct_atrasados
FROM vw_entregas;


-- c) Menor e maior diferença, para ver se há algum valor fora do normal.
-- Resultado: a maior antecipação foi de 147 dias e o maior atraso, de 188 dias.
-- São extremos, mas não são valores impossíveis. Ainda não investiguei se são
-- erros ou casos reais. Como podem distorcer médias, ao calcular o atraso médio
-- vou comparar com a mediana.
-- -----------------------------------------------------------------------------
SELECT
    MIN(dias_diferenca) AS maior_adiantamento,
    MAX(dias_diferenca) AS maior_atraso
FROM vw_entregas;


-- -----------------------------------------------------------------------------
-- 2) Nota média: pedidos atrasados vs. no prazo
-- Pergunta: pedidos atrasados recebem notas piores?
--
-- 2.1) Versão simples, juntando vw_entregas direto com order_reviews.
-- Problema: 547 pedidos têm mais de uma avaliação e aparecem repetidos no JOIN,
-- então pesam mais na média. Uso LEFT JOIN e COUNT(review_score), que conta só
-- linhas com nota (COUNT(*) contaria também os pedidos sem avaliação).
-- Resultado: nota média de 4,29 no prazo e 2,27 atrasados (rodei essa versão
-- antes de corrigir a contagem, então guardei só as médias).
-- -----------------------------------------------------------------------------
SELECT
    v.atrasado,
    ROUND(AVG(od.review_score), 2) AS nota_media,
    COUNT(od.review_score) AS qtd_avaliacoes
FROM vw_entregas v
LEFT JOIN order_reviews od
    ON v.order_id = od.order_id
GROUP BY v.atrasado;


-- 2.2) Versão tratada: uma nota por pedido (decisão 015).
-- A CTE reduz as avaliações a uma linha por pedido, com a média das notas dele,
-- e só depois calculo a média de cada grupo. Assim todo pedido pesa igual.
-- INNER JOIN porque só quero pedidos com avaliação. Não arredondo dentro da
-- CTE, só no resultado final.
-- Resultado: 89.443 pedidos no prazo com nota média de 4,29 e 6.381 atrasados
-- com 2,27. A soma (95.824) bate com a CTE.
-- Comparando com a versão simples, as médias não mudaram, então a duplicidade
-- de avaliações pesava pouco (547 pedidos, cerca de 0,55%).
-- Conclusão: pedidos atrasados têm nota média cerca de 2 pontos menor. Isso é
-- uma associação, não prova que o atraso causa a nota baixa.
-- Ficam de fora desta média 646 pedidos entregues sem avaliação (0,67%).
-- -----------------------------------------------------------------------------
WITH avaliacoes_por_id AS (
    SELECT
        o.order_id,
        v.atrasado,
        AVG(o.review_score) AS nota_media
    FROM vw_entregas v
    INNER JOIN order_reviews o
        ON v.order_id = o.order_id
    GROUP BY o.order_id, v.atrasado
)
SELECT
    atrasado,
    COUNT(*) AS qtd,
    ROUND(AVG(nota_media), 2) AS nota_media
FROM avaliacoes_por_id
GROUP BY atrasado;


-- -----------------------------------------------------------------------------
-- 3) Atraso por estado do cliente
-- Pergunta: em quais estados os pedidos mais atrasam?
-- Junto vw_entregas com customers pelo customer_id (INNER JOIN, porque não há
-- pedidos sem cliente) e agrupo por estado. Mostro o total de pedidos ao lado
-- do percentual, porque estado com poucos pedidos tem percentual instável.
--
-- Conferência: a soma dos totais dá 96.470 e a dos atrasados dá 6.534, os
-- mesmos números da vw_entregas.
--
-- Resultado (taxa geral: 6,77%):
--  * Maiores taxas: AL 21,41%, MA 17,43%, SE 15,22%, PI 13,87% e CE 13,76%.
--    Todos do Nordeste, com amostras de centenas de pedidos (335 a 1.279).
--  * RJ chama atenção: 12,11% em 12.350 pedidos, uma amostra grande. Não é do
--    Nordeste e tem taxa parecida com a da BA (12,16%).
--  * Menores taxas: AM 2,76%, RO 2,88%, AP 2,99%, AC 3,75%, PR 4,04% e SP 4,49%.
--  * Em número absoluto, SP (1.820) e RJ (1.495) concentram mais da metade dos
--    atrasos, por causa do volume de pedidos. Taxa e quantidade contam histórias
--    diferentes.
--  * Cuidado com estados pequenos: RR tem 41 pedidos (5 atrasados), AP 67, AC 80
--    e AM 145. Um ou dois atrasos a mais mudam muito o percentual.
--
-- Observação vs. hipótese:
--  * Observação: o atraso é maior no Nordeste e no RJ e menor em SP e no Sul.
--  * Hipótese 1: a distância até os vendedores explica parte do Nordeste. Ainda
--    não testei, vou testar no Python.
--  * Hipótese 2: os estados do Norte (AM, RO, AP, AC) são distantes e mesmo
--    assim têm taxa baixa, o que sugere que a distância sozinha não explica. Pode
--    ser que o prazo estimado seja mais folgado nessas regiões. Vale comparar o
--    prazo prometido por estado.
-- -----------------------------------------------------------------------------
SELECT
    c.customer_state,
    COUNT(*) AS total_pedidos,
    SUM(v.atrasado) AS qtd_pedidos_atrasados,
    ROUND(100 * SUM(v.atrasado) / COUNT(*), 2) AS pct_atrasados
FROM vw_entregas v
INNER JOIN customers c
    ON v.customer_id = c.customer_id
GROUP BY c.customer_state
ORDER BY pct_atrasados DESC;


-- -----------------------------------------------------------------------------
-- 4) Atraso por categoria de produto
-- Pergunta: quais categorias têm maior percentual de pedidos atrasados?
--
-- O que se conta: order_items tem um registro por item, e um pedido pode ter
-- vários itens, inclusive de categorias diferentes. Para cada pedido contar uma
-- vez só por categoria, uso SELECT DISTINCT em pares (pedido, categoria). Um
-- pedido com itens de duas categorias entra nas duas, então a soma dos totais
-- por categoria passa de 96.470.
--
-- Nome da categoria (decisão 013):
--  * com tradução: uso o nome em inglês;
--  * com categoria mas sem tradução (13 produtos): mantenho o nome em português;
--  * sem categoria (610 produtos): 'sem_categoria'.
-- Por isso a tradução entra com LEFT JOIN: com INNER JOIN esses produtos
-- sumiriam da análise sem aviso.
-- -----------------------------------------------------------------------------

-- 4.1) Conferência: um registro por pedido e categoria.
-- Esperado: 96.470 pedidos distintos, se todo pedido entregue tiver itens.
-- Resultado: 97.268 linhas e 96.470 pedidos distintos. Os pedidos distintos
-- batem com a vw_entregas, então nenhum pedido ficou de fora. As 798 linhas a
-- mais vêm de pedidos com itens de mais de uma categoria, que aparecem em cada
-- uma delas.
-- -----------------------------------------------------------------------------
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
    COUNT(*) AS linhas,
    COUNT(DISTINCT order_id) AS pedidos_distintos
FROM pedido_categoria;


-- 4.2) Percentual de atrasos por categoria.
-- Só mostro categorias com pelo menos 100 pedidos, porque abaixo disso um atraso
-- a mais já muda o percentual em 1 ponto percentual ou mais. O valor 100 é uma
-- escolha minha, e não uma regra estatística.
-- A soma dos totais passa de 96.470, porque pedidos com itens de mais de uma
-- categoria entram em cada uma delas.
--
-- Resultado (taxa geral: 6,77%):
--  * Maior taxa: audio, 11,78% (348 pedidos). Menor: construction_tools_safety,
--    2,52% (159 pedidos, 4 atrasados).
--  * As categorias de maior volume ficam perto da taxa geral: health_beauty
--    7,51%, bed_bath_table 7,43%, watches_gifts 7,39%, furniture_decor 7,12%,
--    sports_leisure 6,57% e computers_accessories 6,39%.
--  * As menores taxas vêm de categorias pequenas (159 a 274 pedidos), então são
--    pouco confiáveis. Algumas do topo também têm amostra pequena, como
--    fashion_underwear_beach (117 pedidos) e christmas_supplies (125).
--  * sem_categoria (1.392 pedidos, 7,26%) reúne produtos variados e não deve ser
--    lida como uma categoria de verdade.
--
-- Observação: a variação entre categorias (2,52% a 11,78%) é menor que entre
-- estados (2,76% a 21,41%), e as categorias grandes ficam perto da média.
-- Hipótese: a localização do cliente pesa mais no atraso do que o tipo de
-- produto. Ainda não testei isso (por exemplo, olhando as categorias dentro de
-- cada estado).
-- -----------------------------------------------------------------------------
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
    SUM(atrasado) AS qtd_pedidos_atrasados,
    ROUND(100 * SUM(atrasado) / COUNT(*), 2) AS pct_atrasados
FROM pedido_categoria
GROUP BY categoria
HAVING COUNT(*) >= 100
ORDER BY pct_atrasados DESC;


-- -----------------------------------------------------------------------------
-- 5) Atraso por vendedor
-- Pergunta: o atraso se concentra em poucos vendedores?
--
-- Mesmo cuidado das categorias: order_items tem um registro por item, então um
-- vendedor com 3 itens no mesmo pedido apareceria 3 vezes. Antes de contar,
-- reduzo a uma linha por par (pedido, vendedor) com SELECT DISTINCT. Um pedido
-- com itens de vendedores diferentes entra em cada um deles.
-- A tabela sellers não é necessária aqui, porque order_items já tem o seller_id.
--
-- 5.1) Conferência: um registro por pedido e vendedor.
-- Esperado: 96.470 pedidos distintos.
-- Resultado: X linhas e 96.470 pedidos distintos. Os pedidos distintos batem
-- com a vw_entregas, então nenhum pedido ficou de fora. As linhas a mais vêm de
-- pedidos com itens de mais de um vendedor, que aparecem em cada um.
-- -----------------------------------------------------------------------------
WITH pedido_vendedor AS (
    SELECT DISTINCT
        v.order_id,
        oi.seller_id,
        v.atrasado
    FROM vw_entregas v
    INNER JOIN order_items oi
        ON v.order_id = oi.order_id
)
SELECT
    COUNT(*) AS linhas,
    COUNT(DISTINCT order_id) AS pedidos_distintos
FROM pedido_vendedor;


-- 5.2) Os 20 vendedores com mais pedidos atrasados.
-- Ordeno pela quantidade de atrasados e não pela taxa: para saber onde o atraso
-- se concentra importa quantos pedidos atrasaram, e um vendedor pequeno com taxa
-- alta pesa pouco no total. Mostro o total de pedidos e a taxa ao lado, para ver
-- se o volume de atrasos vem de volume de vendas ou de uma taxa alta.
--
-- Resultado (taxa geral: 6,77%):
--  * Os 20 primeiros somam 1.611 atrasos, cerca de 25% dos 6.534 no máximo (um
--    pedido com vendedores diferentes entra em cada um, então a soma por
--    vendedor pode passar dos 6.534). São menos de 1% dos 3.095 vendedores.
--  * 13 dos 20 têm de 910 a 1.819 pedidos, com taxas de 5,2% a 10,5%, ao redor
--    da média. Aparecem no topo sobretudo pelo volume de vendas.
--  * Alguns se destacam pela taxa, com volume real: 06a2c3... (19,02% em 389
--    pedidos), 8160255... (13,68% em 380), 7d13fc... (11,47% em 558) e
--    4869f7... (10,50% em 1.124).
-- Hipótese: esses vendedores são candidatos a acompanhamento. Por que atrasam
-- (região, categoria, estoque) eu não sei, os dados desta consulta não mostram.
-- -----------------------------------------------------------------------------
WITH pedido_vendedor AS (
    SELECT DISTINCT
        v.order_id,
        oi.seller_id,
        v.atrasado
    FROM vw_entregas v
    INNER JOIN order_items oi
        ON v.order_id = oi.order_id
)
SELECT
    seller_id,
    COUNT(*) AS total_pedidos,
    SUM(atrasado) AS qtd_pedidos_atrasados,
    ROUND(100 * SUM(atrasado) / COUNT(*), 2) AS pct_atrasados
FROM pedido_vendedor
GROUP BY seller_id
ORDER BY qtd_pedidos_atrasados DESC
LIMIT 20;


-- 5.3) Concentração: quanto dos atrasos os 20 vendedores com mais atrasos
-- respondem?
-- Passos: (1) uma linha por vendedor com o número de atrasados; (2) numerar os
-- vendedores do que mais atrasa para o que menos atrasa (ROW_NUMBER); (3) somar
-- os atrasos dos 20 primeiros e dividir pelo total.
-- O total é a soma dos atrasos por vendedor, a mesma base do numerador. Não uso
-- os 6.534 pedidos distintos porque um pedido com itens de vendedores
-- diferentes conta em cada um, e misturar as duas bases deixaria a conta torta.
-- Conferência: atrasos_top_20 deve dar 1.611, a soma dos 20 da consulta 5.2.
-- Resultado: os 20 vendedores com mais atrasos somam 1.611 atrasos, de 6.547 no
-- total (24,61%). Os 6.547 passam dos 6.534 pedidos atrasados distintos por 13,
-- o que é compatível com pedidos de mais de um vendedor contando em cada um (não
-- investiguei esses 13 casos).
-- Conclusão: 20 vendedores, menos de 1% dos 3.095, respondem por cerca de um
-- quarto dos atrasos. Para saber se isso é muito, falta comparar com a fatia
-- de pedidos que eles representam (cerca de 20% pelas minhas contas, ainda sem
-- confirmar).
-- -----------------------------------------------------------------------------
WITH pedido_vendedor AS (
    SELECT DISTINCT
        v.order_id,
        oi.seller_id,
        v.atrasado
    FROM vw_entregas v
    INNER JOIN order_items oi
        ON v.order_id = oi.order_id
),
atrasos_por_vendedor AS (
    SELECT
        seller_id,
        SUM(atrasado) AS qtd_atrasados
    FROM pedido_vendedor
    GROUP BY seller_id
),
ranking AS (
    SELECT
        seller_id,
        qtd_atrasados,
        ROW_NUMBER() OVER (ORDER BY qtd_atrasados DESC) AS posicao
    FROM atrasos_por_vendedor
)
SELECT
    SUM(CASE WHEN posicao <= 20 THEN qtd_atrasados ELSE 0 END) AS atrasos_top_20,
    SUM(qtd_atrasados) AS atrasos_total,
    ROUND(100 * SUM(CASE WHEN posicao <= 20 THEN qtd_atrasados ELSE 0 END)
          / SUM(qtd_atrasados), 2) AS pct_top_20
FROM ranking;


-- -----------------------------------------------------------------------------
-- 6) Receita em pedidos atrasados
-- Pergunta: quanto dinheiro está em pedidos atrasados e que fatia da receita
-- isso representa?
--
-- Definição de receita (decisão 017): uso a soma de price dos itens, o valor da
-- mercadoria. O frete aparece em coluna separada, mas não entra no número
-- principal.
--
-- Cuidados:
--  * order_items tem um registro por item, então COUNT(*) contaria itens. Para
--    contar pedidos uso COUNT(DISTINCT order_id).
--  * Para a receita, o SUM direto está certo: cada item entra uma vez, então não
--    precisa de DISTINCT.
--  * O percentual é a receita do grupo dividida pela receita dos dois grupos
--    juntos, que calculo com uma subconsulta sobre a própria CTE.
--
-- Conferência: pedidos 89.936 (no prazo) e 6.534 (atrasados), somando 96.470, e
-- os dois percentuais somando 100.
--
-- Resultado:
--  * No prazo: 89.936 pedidos e R$ 12.234.324,59 de receita (92,54%), com valor
--    médio de R$ 136,03 por pedido.
--  * Atrasados: 6.534 pedidos e R$ 985.924,34 de receita (7,46%), com valor
--    médio de R$ 150,89 por pedido.
--  * Os atrasados são 6,77% dos pedidos e 7,46% da receita. O valor médio do
--    pedido atrasado é cerca de 11% maior que o do pedido no prazo.
-- Observação: os pedidos atrasados valem um pouco mais, em média. A diferença é
-- pequena e não sei a causa (poderia ser mais itens por pedido ou produtos mais
-- caros), não testei.
-- Cuidado: "receita exposta" é o valor dos pedidos que chegaram atrasados, não
-- uma estimativa de perda.
-- -----------------------------------------------------------------------------
WITH por_grupo AS (
    SELECT
        v.atrasado,
        COUNT(DISTINCT v.order_id) AS qtd_pedidos,
        SUM(oi.price) AS receita,
        SUM(oi.freight_value) AS total_frete
    FROM vw_entregas v
    INNER JOIN order_items oi
        ON v.order_id = oi.order_id
    GROUP BY v.atrasado
)
SELECT
    atrasado,
    qtd_pedidos,
    receita,
    total_frete,
    ROUND(receita / qtd_pedidos, 2) AS valor_medio_pedido,
    ROUND(100 * receita / (SELECT SUM(receita) FROM por_grupo), 2) AS pct_receita
FROM por_grupo
ORDER BY atrasado;


-- -----------------------------------------------------------------------------
-- 7) Atraso por mês
-- Pergunta: como a taxa de atraso evoluiu mês a mês?
-- Agrupo pelo mês da compra (order_purchase_timestamp) e não pelo da entrega,
-- porque o atraso é uma propriedade do pedido (decisão 018).
-- DATE_FORMAT com '%Y-%m' gera um texto como 2017-11, que ordena na ordem certa.
--
-- Conferência: a soma dos totais dá 96.470 e a dos atrasados dá 6.534.
--
-- Resultado (taxa geral: 6,77%):
--  * Três meses se destacam: 2017-11 (12,40%), 2018-02 (14,13%) e 2018-03
--    (18,96%). Juntos têm cerca de 22% dos pedidos (20.846), mas quase metade
--    dos atrasos (3.158 de 6.534, 48%).
--  * Nos outros meses de 2017 e 2018 a taxa fica entre 1,16% (2018-06, o menor
--    valor) e 7,46% (2017-12).
--  * 2017-11 também é o mês com mais pedidos até ali (7.288), o que sugere
--    pressão de volume.
--  * Os três primeiros meses da lista (2016-09, 2016-10 e 2016-12) têm 1, 265
--    e 1 pedido, então o percentual deles não significa nada (2016-09 aparece
--    com 100% por causa de 1 pedido).
--
-- Observação: o atraso se concentra no tempo, em poucos meses, e não se espalha
-- de forma uniforme.
-- Hipóteses, não testadas:
--  * 2017-11 pode estar ligado à Black Friday, com volume maior que a
--    capacidade de entrega.
--  * Não sei explicar 2018-02 e 2018-03.
--  * A vw_entregas só tem pedidos já entregues. Nos meses mais recentes, os que
--    ainda estavam em trânsito na extração dos dados ficam de fora, o que pode
--    subestimar a taxa desses meses.
-- -----------------------------------------------------------------------------
SELECT
    DATE_FORMAT(order_purchase_timestamp, '%Y-%m') AS mes,
    COUNT(*) AS total_pedidos,
    SUM(atrasado) AS pedidos_atrasados,
    COUNT(*) - SUM(atrasado) AS pedidos_no_prazo,
    ROUND(100 * SUM(atrasado) / COUNT(*), 2) AS pct_atrasados
FROM vw_entregas
GROUP BY mes
ORDER BY mes ASC;
