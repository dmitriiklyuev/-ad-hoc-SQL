/* Проект «Разработка витрины и решение ad-hoc задач»
 * Цель проекта: подготовка витрины данных маркетплейса «ВсёТут»
 * и решение четырех ad hoc задач на её основе
 * 
 * Автор: Клюев Дмитрий Алексеевич
 * Дата: 6.09.2025 
*/
 


/* Часть 1. Разработка витрины данных */
WITH top_regions AS 
(
    SELECT region
    FROM ds_ecom.orders 
    JOIN ds_ecom.users USING (buyer_id)
    GROUP BY region
    ORDER BY COUNT(order_id) DESC
    LIMIT 3
),
orders_info_table AS 
(
    SELECT 
        order_id,
        FIRST_VALUE(payment_type) OVER(PARTITION BY order_id ORDER BY payment_sequential ASC) AS first_payment,
        MAX(CASE WHEN payment_type = 'промокод' THEN 1 ELSE 0 END) OVER(PARTITION BY order_id) AS promo_order,
        MAX(CASE WHEN payment_installments > 1 THEN 1 ELSE 0 END) OVER(PARTITION BY order_id) AS installment_checker
    FROM ds_ecom.order_payments
),
orders_price_table AS 
(
    SELECT 
        DISTINCT o.order_id,       --уникальные заказы
        SUM(price) + SUM(delivery_cost) AS order_price
    FROM ds_ecom.orders AS o 
    JOIN ds_ecom.order_items AS oi USING (order_id)
    WHERE order_status = 'Доставлено'
    GROUP BY o.order_id 
),
user_orders_table AS 
(
    SELECT 
        DISTINCT o.order_id,
        u.user_id,
        u.region,
        MAX(CASE WHEN first_payment = 'денежный перевод' THEN 1 ELSE 0 END) AS used_money_transfer_checker,
        MAX(installment_checker) AS installment_checker,
        MAX(promo_order) AS promo_checker,
        MAX(order_price) AS order_price
    FROM ds_ecom.orders o
    JOIN ds_ecom.users u USING (buyer_id)
    JOIN orders_info_table USING (order_id)
    LEFT JOIN orders_price_table USING (order_id)                
    WHERE o.order_status IN ('Доставлено', 'Отменено') AND u.region IN (SELECT region FROM top_regions)
    GROUP BY o.order_id, u.user_id, u.region
),
rating_info_table AS (         --ДОБАВИЛ НОВЫЙ CTE ЧТОБЫ ПОСЧИТАТЬ СНАЧАЛА СРЕДНИЙ РЕЙТИНГ ДЛЯ КАЖДОГО ЗАКАЗА	
	SELECT  
		order_id,
		AVG(CASE WHEN review_score >= 10 THEN review_score/10 ELSE review_score END) AS avg_order_rating
	FROM ds_ecom.order_reviews 
	GROUP BY order_id
),
user_region_stats AS (
    SELECT 
        user_id,
        region,
        COUNT(DISTINCT o.order_id) AS total_orders, --уникальные заказы 
        MIN(order_purchase_ts) AS first_order_ts,
        MAX(order_purchase_ts) AS last_order_ts,
        MAX(order_purchase_ts) - MIN(order_purchase_ts) AS lifetime,
        SUM(CASE WHEN order_status = 'Отменено' THEN 1 ELSE 0 END) AS num_canceled_orders,
        COUNT(rit.order_id) AS num_orders_with_rating,     --считаю количество заказов с оценками!
        AVG(avg_order_rating) AS avg_order_rating
    FROM ds_ecom.orders o
    JOIN ds_ecom.users u USING (buyer_id)
    LEFT JOIN rating_info_table rit USING (order_id)  --присоединяю новый СТЕ 
    WHERE o.order_status IN ('Доставлено', 'Отменено') AND u.region IN (SELECT region FROM top_regions)
    GROUP BY user_id, region
),
payment_info AS (
    SELECT 
        user_id,
        region,
        COUNT(DISTINCT order_id) AS total_orders_count,
        SUM(order_price) AS total_order_costs,
        AVG(order_price) AS avg_order_cost,
        SUM(installment_checker) AS num_installment_orders,
        SUM(promo_checker) AS num_orders_with_promo,
        MAX(used_money_transfer_checker) AS used_money_transfer,
        MAX(installment_checker) AS used_installments
    FROM user_orders_table
    GROUP BY user_id, region
)
SELECT 
    urs.user_id,
    urs.region, 
    first_order_ts,
    last_order_ts,
    lifetime,
    total_orders,
    avg_order_rating,
    num_orders_with_rating,
    num_canceled_orders,
    urs.num_canceled_orders::NUMERIC / NULLIF(total_orders, 0) AS canceled_orders_ratio,
    total_order_costs,
    avg_order_cost,
    num_installment_orders,
    num_orders_with_promo,
    used_money_transfer,
    used_installments,
    CASE WHEN num_canceled_orders > 0 THEN 1 ELSE 0 END AS used_cancel
FROM user_region_stats urs 
JOIN payment_info USING (user_id, region)
ORDER BY urs.user_id, urs.region;

--попытался исправить ошибки которы были после первого ревью)

/* Часть 2. Решение ad hoc задач */

/* Задача 1. Сегментация пользователей */
WITH segment_table AS
(
	SELECT 
		DISTINCT user_id,  --уникальные пользователи
		total_orders,
		avg_order_cost,
		CASE 
    	WHEN total_orders = 1 THEN '1 заказ'
    	WHEN total_orders BETWEEN 2 AND 5 THEN '2-5 заказов'
    	WHEN total_orders BETWEEN 6 AND 10 THEN '6-10 заказов'
    	WHEN total_orders >= 11 THEN '11 и более заказов'
		END AS segment
	FROM ds_ecom.product_user_features 
)
SELECT 
	segment,
	COUNT(DISTINCT user_id) AS total_users,  --считаю уникальных пользователей
	AVG(total_orders) AS avg_total_orders,
	AVG(avg_order_cost) AS avg_cost_per_segment
FROM segment_table
GROUP BY segment
ORDER BY total_users DESC;  

-- Самый популярный сегмент: пользователи с одним заказом (60460 человек из 62400 всего), наименее популярный сегмент: '11 и более заказов' - всего 1 пользователь
-- Среднее количество заказов среди всех пользователей варьируется от 1 до 15. Наименьшая средняя стоимость заказа 1244.8 у сегмента '11 и более заказов'
-- Наибольшая средняя стоимость заказа 3324 у сегмента '1 заказ'


/* Задача 2. Ранжирование пользователей */
SELECT
	user_id, 
	avg_order_cost 
FROM ds_ecom.product_user_features 
WHERE total_orders >= 3
ORDER BY avg_order_cost DESC 
LIMIT 15;

-- Наибольший средний чек покупки среди пользователей с тремя и более заказами - 14716,67 у пользователя с user_id = '1da09dd64e235e7c2f29a4faff33535c'  
-- Наименьший средний чек покупки среди пользователей с тремя и более заказами - 5526,67 у пользователя с user_id = '3de0c9303f39b7ccfe69ca11aee19cc6'


/* Задача 3. Статистика по регионам. */
SELECT 
	region,
	COUNT(user_id) AS total_users_per_city,
	SUM(total_orders) AS total_orders_per_city,
	AVG(avg_order_cost) AS avg_orders_cost_per_city,
	SUM(num_installment_orders)::NUMERIC/SUM(total_orders) AS installment_orders_ratio,
	SUM(num_orders_with_promo)::NUMERIC/SUM(total_orders) AS promo_orders_ratio,
	SUM(num_canceled_orders)::NUMERIC/COUNT(user_id) AS users_who_used_cancel_ratio
FROM ds_ecom.product_user_features
GROUP BY region 
ORDER BY total_users_per_city DESC;

-- Больше всего пользователей среди топ 3 регионов в Москве(39404), меньше всего в Новосибирской области(11053)
-- В Москве выделяется общее число заказов(40765), его почти в 2 раза больше, чем в сумме заказов в Санкт-Петербурге и Новосибирской области(в сумме 23831)
-- В Санкт-Петербурге и Новосибирской области средняя стоимость одного заказа примерно одинакова(около 3500), а вот в Москве на несколько сотен меньше(примерно 3200)
-- Примерно половина заказов в каждом городе куплена в рассрочку
-- Примерно 3-4% заказов в каждом городе куплены с использованием промокода
-- Менее 1% пользователей в каждом городе, совершивших отмену заказа хотя бы один раз.


/* Задача 4. Активность пользователей по первому месяцу заказа в 2023 году */
SELECT  
	EXTRACT(MONTH FROM first_order_ts) AS month_of_first_order_2023,
	COUNT(user_id) AS total_users,
	SUM(total_orders) AS total_orders,
	AVG(avg_order_cost) AS avg_order_cost,
	AVG(avg_order_rating) AS avg_order_rating,
	SUM(used_money_transfer)::NUMERIC/COUNT(user_id) AS users_who_used_money_transfers_ratio,
	AVG(lifetime) AS avg_duration_activity 
FROM ds_ecom.product_user_features 
WHERE EXTRACT(YEAR FROM first_order_ts) = 2023
GROUP BY month_of_first_order_2023; 

-- Меньше всего пользователей, совершивших свой первый заказ в 2023 году в 1 месяце(Январь) - 466 пользователей
-- Больше всего пользователей, совершивших свой первый заказ в 2023 году в 11 месяце(Ноябрь) - 4705 пользователей
-- Меньше всего заказов в Январе(500), больше всего в Ноябре(4894)
-- Средняя стоимость одного заказа по месяцам варьируется от 2581(Февраль) до 3311(Сентябрь)
-- Во все месяцы средний рейтинг заказа выше 4
-- Примерно 20% пользователей, использовали денежные переводы при оплате 
-- Наибольшая средняя  продолжительность активности в Январе - больше 12 дней
-- Наименьшая средняя продолжительность активности в Декабре - 2 дня 6 часов.