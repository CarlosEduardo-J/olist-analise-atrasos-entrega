# Diário de decisões

Registro das decisões que tomei ao longo do projeto, com o motivo de cada uma.
Itens marcados com **A confirmar** dependem de uma checagem que ainda não fiz.

---

## Modelagem do banco (`sql/01_criar_banco_e_tabelas.sql`)

### 001 - CEP como `CHAR(5)`
- **Decisão:** guardar o CEP como texto de 5 caracteres.
- **Motivo:** como número, o CEP `01037` viraria `1037` e o cruzamento entre clientes, vendedores e geolocalização falharia.
- **Alternativa descartada:** `INT`.
- **Verificado:** nas 3 tabelas com CEP (`customers`, `sellers` e `geolocation`) todos os valores têm 5 caracteres e vários começam com `0`, então o zero à esquerda foi preservado (ver `03_verificacao_carga.sql`, bloco 3).

### 002 - Sem `FOREIGN KEY` na criação das tabelas
- **Decisão:** criar apenas índices nas colunas usadas em JOIN.
- **Motivo:** prefiro carregar tudo primeiro e checar registros órfãos na etapa de qualidade, em vez de a carga travar por causa de uma FK.
- **Verificado:** conferi 6 relações (`orders`→`customers`; `order_items`→`orders`, `products` e `sellers`; `order_payments`→`orders`; `order_reviews`→`orders`) com `LEFT JOIN` e `IS NULL`, e não há registros órfãos em nenhuma delas (ver `04_qualidade_dados.sql`, bloco 4). Com isso, a carga teria funcionado mesmo com FKs.
- **A decidir:** se adiciono as FKs agora, com `ALTER TABLE`, ou deixo só os índices.

### 003 - Correção de "lenght" para "length"
- **Decisão:** renomear `product_name_lenght` e `product_description_lenght` para `product_name_length` e `product_description_length`.
- **Motivo:** o nome vem com erro de digitação na fonte. Corrigi para evitar o erro se propagar para as consultas e para o dashboard.
- **Impacto:** o nome das colunas no banco difere do CSV. A ordem delas é a mesma, então a carga não é afetada.

### 004 - Chave artificial em `order_reviews`
- **Decisão:** usar uma coluna `id` com `AUTO_INCREMENT` como chave primária, em vez de `review_id`.
- **Motivo:** desconfiei que `review_id` não fosse único, e um pedido pode ter mais de uma avaliação.
- **Verificado:** a tabela tem 99.224 linhas e 98.410 `review_id` distintos, ou seja, 814 linhas a mais por causa de repetição. Nos casos que olhei (os 10 mais repetidos), o mesmo `review_id` aparece em 3 pedidos diferentes. Então `review_id` não identifica uma avaliação sozinho e a chave artificial se justifica (ver `04_qualidade_dados.sql`).
- **Avaliações por pedido:** 98.126 pedidos têm 1 avaliação, 543 têm 2 e 4 têm 3, ou seja, 547 pedidos com mais de uma. Ao juntar `orders` com `order_reviews`, esses pedidos apareceriam em mais de uma linha e inflariam contagens e médias. Ainda preciso definir como tratar isso nas views.
- **Pedidos sem avaliação:** 768. Nas views de métricas preciso usar `LEFT JOIN`, senão eles somem da análise sem aviso.
- **A confirmar:** por que `review_id` se repete. Os dados não explicam a causa.

### 005 - Cliente real é `customer_unique_id`, não `customer_id`
- **Decisão:** nas análises de clientes, usar `customer_unique_id`.
- **Motivo:** `customer_id` é gerado por pedido, então a mesma pessoa pode ter vários.
- **Verificado:** `customers` tem 99.441 `customer_id` e 96.096 `customer_unique_id` distintos, então contar `customer_id` superconta clientes em cerca de 3,4%. Ao agrupar por pessoa, 93.099 têm só 1 `customer_id`, 2.745 têm 2 e as demais têm de 3 a 17, somando 2.997 pessoas com mais de um (cerca de 3%). Os números fecham com os totais da tabela (ver `04_qualidade_dados.sql`, bloco 3).
- **A confirmar:** se cada `customer_id` corresponde a exatamente um pedido. A contagem de 99.441 é igual à de `orders`, o que sugere isso, mas ainda não conferi o vínculo. Se for verdade, as pessoas com mais de um `customer_id` são as que voltaram a comprar.

---

## Carga dos dados (`sql/02_carga_dados.sql`)

### 006 - `LOAD DATA LOCAL INFILE` em vez do Import Wizard
- **Decisão:** carregar os CSVs por script SQL.
- **Motivo:** o script fica versionado no repositório e qualquer pessoa consegue repetir a carga. O wizard é clique em interface e não deixa registro. Também é bem mais rápido para a tabela `geolocation`, que tem cerca de 1 milhão de linhas.
- **Alternativa descartada:** Import Wizard.

### 007 - Campos vazios convertidos em `NULL`
- **Decisão:** ler as colunas que podem vir vazias numa variável e converter com `NULLIF(@var, '')`.
- **Motivo:** o MySQL lê campo vazio como texto vazio, o que dá erro em colunas de data e número. É o caso de datas de entrega em pedidos cancelados e de medidas de produtos.

### 008 - Caminho dos CSVs sem acento
- **Problema:** o `LOAD DATA` não encontrava o arquivo (erro 2) porque o caminho passava por `Usuário`.
- **Decisão:** copiar os CSVs para uma pasta sem acento só para a carga local. Os arquivos em `data/raw/` continuam onde estão.
- **No repositório:** o script usa o placeholder `C:/CAMINHO/PROJETO` e o README avisa que o caminho deve ser ajustado.

### 009 - Terminador de linha `\r\n` em `order_reviews`
- **Problema:** a primeira carga de `order_reviews` terminou com avisos 4096 (`Delimiter '\r' in position 19 in datetime value`).
- **Causa:** esse CSV termina as linhas com `\r\n`, e os demais com `\n`. Com `\n`, o `\r` ficava grudado na última coluna (`review_answer_timestamp`).
- **Decisão:** usar `LINES TERMINATED BY '\r\n'` só nesse bloco.
- **Resultado:** `99224` linhas carregadas, mesmo número de registros do CSV, com `Warnings: 0`.

---

## Verificação da carga (`sql/03_verificacao_carga.sql`)

### 010 - Contagem dos CSVs com `Import-Csv`
- **Decisão:** conferir a carga comparando o `COUNT(*)` de cada tabela com a contagem de registros de cada CSV, feita no PowerShell com `(Import-Csv arquivo.csv).Count`.
- **Motivo:** o `Import-Csv` conta registros, não linhas de texto. Isso importa em `order_reviews`, porque os comentários têm quebras de linha dentro das aspas.
- **Resultado:** as 9 contagens bateram, sem linhas perdidas nem duplicadas.

### 011 - Datas ausentes em `orders` ficam como `NULL`
- **Decisão:** não preencher nem estimar as datas que faltam. Mantenho como `NULL`.
- **Motivo:** preencher seria inventar dado. Antes de decidir, olhei onde os `NULL` aparecem: dos 2.965 pedidos sem data de entrega, 1.850 estão em status que não chegam à entrega (canceled, unavailable, invoiced, processing, created, approved), 1.107 estão em `shipped` e 8 em `delivered`. Ou seja, na maior parte dos casos o `NULL` faz sentido.
- **Impacto:** as médias e contagens de atraso ignoram `NULL` por padrão no MySQL, então não preciso tratar isso a cada consulta.

### 012 - Análise de atraso só com pedidos `delivered` e data de entrega preenchida
- **Decisão:** deixar de fora da análise de atraso qualquer pedido sem `order_delivered_customer_date`.
- **Motivo:** sem a data de entrega não consigo calcular atraso. Pedidos cancelados ou que nunca chegaram à entrega também não têm atraso para medir.
- **Impacto:** 8 pedidos `delivered` ficam de fora, cerca de 0,008% dos 96.478 entregues. Não deve mudar o resultado.
- **Sobre os 8 pedidos `delivered` sem data:** olhei as outras datas deles e estão preenchidas. Isso sugere que a falha foi só no registro da entrega, mas não consigo confirmar a causa pelos dados.
- **A confirmar:** o que aconteceu com os 1.107 pedidos `shipped` sem entrega registrada. Podem ter sido pedidos ainda em trânsito quando o dataset foi extraído ou podem ter sido extraviados. Os dados desta etapa não distinguem, então pode virar uma análise à parte.

---

## Qualidade dos dados (`sql/04_qualidade_dados.sql`)

### 013 - Produtos sem categoria ou sem tradução
- **Problema:** em `products`, 610 produtos não têm categoria (`NULL`) e 13 têm categoria sem tradução em `product_category_translation`: `pc_gamer` (3 produtos) e `portateis_cozinha_e_preparadores_de_alimentos` (10).
- **Impacto:** na análise por categoria, esses produtos somem de um `JOIN` comum ou aparecem sem nome em inglês.
- **Decisão:** na análise por categoria, junto com a tabela de tradução por `LEFT JOIN` e uso `COALESCE`: nome em inglês quando existe, nome em português nos 13 produtos sem tradução e `sem_categoria` nos 610 sem categoria. Assim nenhum pedido some da análise (conferi: 96.470 pedidos distintos, o mesmo da `vw_entregas`).
- **Cuidado:** `sem_categoria` reúne produtos variados, então não interpreto o resultado dela como o de uma categoria.

---

## Métricas de entrega (`sql/05_views_metricas.sql`)

### 014 - Regra de atraso: dias de calendário, atrasado só se a diferença for maior que 0
- **Decisão:** calcular a diferença com `DATEDIFF(entrega, estimada)` e considerar o pedido atrasado só quando o resultado é maior que 0. Criei a view `vw_entregas` com essa regra, para o Python e o Power BI usarem a mesma definição.
- **Motivo:** a data estimada vem sempre às 00:00:00, e o `DATEDIFF` compara dias de calendário. Uma entrega às 15h do dia estimado conta como no prazo, porque a promessa ao cliente é "até aquele dia". Comparando os horários direto, essa entrega apareceria como atrasada.
- **Resultado:** 6.534 dos 96.470 pedidos entregues atrasaram (6,77%).
- **A confirmar:** a diferença varia de -147 a 188 dias. Ainda não investiguei se os extremos são erros ou casos reais. Podem distorcer médias, então vou comparar média e mediana.

### 015 - Uma nota por pedido: média das avaliações do pedido
- **Decisão:** quando um pedido tem mais de uma avaliação, uso a média das notas dele, para cada pedido entrar uma vez só na análise.
- **Motivo:** 547 pedidos têm 2 ou 3 avaliações. Juntando direto, eles aparecem repetidos e pesam mais na média. A média usa todas as avaliações do pedido e dá o mesmo peso a cada pedido.
- **Alternativa descartada:** ficar com a avaliação mais recente. Exigiria uma window function e descartaria avaliações.
- **Resultado:** nota média de 4,29 nos pedidos no prazo (89.443) e 2,27 nos atrasados (6.381). As médias são iguais às da versão sem tratamento, então a duplicidade pesava pouco.
- **Observação:** 646 pedidos entregues não têm avaliação (0,67%) e ficam fora desta média.

### 016 - Mínimo de 100 pedidos para mostrar uma categoria
- **Decisão:** na análise de atraso por categoria, mostro só categorias com pelo menos 100 pedidos (`HAVING COUNT(*) >= 100`).
- **Motivo:** com menos de 100 pedidos, um atraso a mais muda a taxa em 1 ponto percentual ou mais, e a taxa fica instável.
- **Observação:** o 100 é uma escolha minha, não uma regra estatística. Categorias perto do corte, como `fashion_underwear_beach` (117 pedidos), ainda têm taxa frágil. Um corte maior deixaria o resultado mais confiável, mas mostraria menos categorias.

### 017 - Receita exposta aos atrasos: soma do preço dos itens
- **Decisão:** considerar receita como a soma de `price` dos itens (o valor da mercadoria). O frete aparece em coluna separada, mas não entra no número principal.
- **Motivo:** o que quero medir é o valor das mercadorias em pedidos atrasados, e o frete cobre o transporte.
- **Impacto:** o percentual quase não muda se eu incluir o frete (cerca de 7,5% nas duas definições), mas o valor absoluto muda: R$ 985,9 mil só em mercadoria contra R$ 1,15 milhão com o frete.
- **Resultado:** os 6.534 pedidos atrasados somam R$ 985.924,34, ou 7,46% da receita de itens, contra 6,77% dos pedidos. O valor médio é R$ 150,89 por pedido atrasado e R$ 136,03 por pedido no prazo.
- **Cuidado:** "receita exposta" é o valor dos pedidos entregues com atraso, não uma estimativa de perda.

### 018 - Atraso mensal agrupado pelo mês da compra
- **Decisão:** na evolução mensal do atraso, agrupo pelo mês de `order_purchase_timestamp`, e não pelo mês da entrega.
- **Motivo:** o atraso é uma propriedade do pedido, então a pergunta que quero responder é se os pedidos feitos em cada mês atrasaram mais.
- **Resultado:** três meses concentram quase metade dos atrasos: 2017-11 (12,40%), 2018-02 (14,13%) e 2018-03 (18,96%) somam 3.158 dos 6.534 atrasos (48%) com 22% dos pedidos.
- **Cuidado:** a `vw_entregas` só tem pedidos já entregues, o que pode subestimar a taxa dos meses mais recentes, porque os pedidos ainda em trânsito na extração ficam de fora.

---

## Views para o dashboard (`sql/06_views_dashboard.sql`)

### 019 - Padrão das views: nomes iguais, sem ORDER BY e sem filtro escondido
- **Decisão:** todas as views usam os mesmos nomes de coluna (`total_pedidos`, `pedidos_atrasados`, `pct_atrasados`), não têm `ORDER BY` e não escondem filtros, exceto o corte de 100 pedidos por categoria (decisão 016).
- **Motivo:** o Power BI e o Python leem as views sem precisar traduzir nomes, e quem consome ordena e filtra do lado dele. O MySQL costuma ignorar o `ORDER BY` dentro de uma view.
- **Resultado:** conferi as 6 views contra os resultados do `05` e todas bateram.

---

## Enriquecimento (`notebooks/02_enriquecimento.ipynb`)

### 020 - Uma coordenada por CEP: média dos pontos dentro do Brasil
- **Decisão:** reduzi a tabela `geolocation` a uma coordenada por CEP, com a média da latitude e da longitude dos pontos que estão dentro de um retângulo aproximado do Brasil (latitude de -34 a 6 e longitude de -74 a -34).
- **Motivo:** a tabela tem vários pontos por CEP, e um ponto fora do país distorceria a média do CEP dele. Por isso o filtro vem antes do agrupamento.
- **Resultado:** 42 dos 1.000.163 pontos (0,004%) estavam fora do retângulo. Ficaram 19.010 CEPs com coordenada.
- **Limitação:** o ponto é a média do CEP de 5 dígitos, e não o endereço, então a distância é aproximada.

### 021 - Distância por par pedido-vendedor; pares sem coordenada ficam de fora
- **Decisão:** calculei a distância em linha reta (Haversine) para cada par (pedido, vendedor) e deixei de fora das análises de distância os pares sem coordenada.
- **Motivo:** um pedido com itens de vendedores diferentes tem distâncias diferentes. Os pares sem coordenada vêm de CEPs que não existem na tabela de geolocalização.
- **Resultado:** 97.811 pares para 96.470 pedidos (1.341 pares a mais, de pedidos com mais de um vendedor). 487 pares (0,50%) ficaram sem distância. A distância mediana é 434 km, a média 600 km e a máxima 3.399 km, e a mediana por estado do cliente vai de 164 km (SP) a 3.303 km (RR).
- **Limitação:** é distância em linha reta, e não o trajeto por estrada.

---

## Distância e atraso (`notebooks/04_distancia_e_atraso.ipynb`)

### 022 - Faixas de distância por quintis e sem teste estatístico formal
- **Decisão:** dividi a distância em 5 faixas com o mesmo número de pares (quintis) e comparei a taxa de atraso de cada uma, primeiro no total e depois dentro de cada região do cliente. Não usei teste estatístico formal.
- **Motivo:** quintis evitam escolher cortes arbitrários. Com quase 100 mil pares, qualquer diferença daria significativa em um teste, então preferi mostrar o tamanho da diferença em pontos percentuais. Olhar dentro de cada região separa o efeito da distância do da região.
- **Resultado:** a taxa sobe de 4,50% (0-116 km) para 9,55% (875-3.399 km). Na faixa mais longa, a taxa varia de 5,80% (Centro-Oeste) a 12,88% (Nordeste), então a região pesa mesmo com distância parecida.
- **Limitação:** só mostro combinações região-faixa com pelo menos 200 pares (escolha minha) e não separei o efeito dos meses de pico.

### 023 - Dados do IBGE fora do escopo
- **Decisão:** não usar dados do IBGE neste projeto, e remover o `coleta_ibge.py` e o notebook de coleta.
- **Motivo:** o objetivo é um projeto que eu consiga explicar por inteiro. A distância calculada a partir da geolocalização já responde à pergunta central, e a comparação por região foi feita com um dicionário simples de estado para região, sem fonte externa.
- **Possível continuação:** cruzar o atraso com indicadores por estado (como PIB per capita) em um projeto futuro.

### 024 - Vendedores: taxa de atraso comparada com a distância mediana de cada um
- **Decisão:** para saber se o atraso dos vendedores vem da distância, comparei a taxa de atraso com a distância mediana de cada vendedor, destacando os 20 com mais atrasos. No gráfico só entram vendedores com pelo menos 100 pares (escolha minha).
- **Motivo:** se um vendedor atrasa muito mesmo vendendo a uma distância comum, a causa não é a distância.
- **Resultado:** 19 dos 20 vendedores com mais atrasos têm distância mediana entre 194 e 576 km, perto da mediana geral (434 km). Quatro vendedores de SP têm taxa de 10,31% a 13,23% com distância parecida. A exceção é o 06a2c3 (MA), a 2.267 km e com 18,86% de atraso.
- **Limitação:** não separei o destino dos pedidos de cada vendedor nem os meses de pico, que também influenciam a taxa.