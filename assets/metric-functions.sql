-- ============================================================
-- 指标函数模板（Postgres / PostgREST）
-- 用途：把口径固定在一个地方，页面与消息统一调用
-- 说明：表名与列名按项目替换；本文件不含任何业务数据
-- 约定：所有函数 security definer，并显式 grant 给需要的角色
-- ============================================================

-- 0. 统一「今天」：不要用 current_date，跨时区会差一天
create or replace function biz_today() returns date
language sql stable as $$
  select (now() at time zone 'Asia/Shanghai')::date
$$;

-- 1. 取成聚合（区间口径：先汇总再相除，禁止对日均值取平均）
--    过滤单批 < 5 斤的噪声批次
create or replace function yield_agg(
  p_store text,
  p_from  date,
  p_to    date
) returns table (
  gross_w      numeric,   -- 来货合计
  usable_w     numeric,   -- 可用肉
  utilized_w   numeric,   -- 利用率分子
  hotpot_w     numeric,   -- 火锅肉
  stir_w       numeric,
  brisket_w    numeric,
  skewer_w     numeric,
  fat_w        numeric,
  stock_w      numeric,   -- 完整库存（存肉+存牛腩+存牛舌）
  yield_rate   numeric,   -- 取成率
  util_rate    numeric,   -- 利用率
  use_rate     numeric    -- 使用率
)
language sql stable security definer as $$
  with base as (
    select
      coalesce(sum(gross_weight), 0)                              as gross_w,
      coalesce(sum(usable_weight), 0)                             as usable_w,
      coalesce(sum(utilized_weight), 0)                           as utilized_w,
      -- 火锅肉 = 来货 - 牛油 - 牛腩 - 串 - 炒肉 - 存肉
      coalesce(sum(gross_weight - fat_w - brisket_w - skewer_w - stir_w - stock_meat), 0) as hotpot_w,
      coalesce(sum(stir_w), 0)                                    as stir_w,
      coalesce(sum(brisket_w), 0)                                 as brisket_w,
      coalesce(sum(skewer_w), 0)                                  as skewer_w,
      coalesce(sum(fat_w), 0)                                     as fat_w,
      coalesce(sum(stock_meat + stock_brisket + stock_tongue), 0) as stock_w
    from yield_records
    where store = p_store
      and date between p_from and p_to
      and gross_weight >= 5          -- 噪声过滤，必须
  )
  select
    gross_w, usable_w, utilized_w, hotpot_w, stir_w, brisket_w, skewer_w, fat_w, stock_w,
    case when gross_w > 0 then round(usable_w::numeric   / gross_w * 100, 1) end as yield_rate,
    case when gross_w > 0 then round(utilized_w::numeric / gross_w * 100, 1) end as util_rate,
    case when gross_w > 0 then round(hotpot_w::numeric   / gross_w * 100, 1) end as use_rate
  from base
$$;

-- 2. 营业聚合：字段级双源合并
--    平台日报 plat + 门店填报 manual，同日同店 FULL JOIN
create or replace function ops_agg(
  p_store text,
  p_from  date,
  p_to    date
) returns table (
  d            date,
  revenue      numeric,
  net_revenue  numeric,
  order_count  int,
  tables_open  int,
  diners       int,
  open_rate    numeric,
  turn_rate    numeric,
  avg_check    numeric,
  table_avg    numeric
)
language sql stable security definer as $$
  with plat as (
    select date as d,
           sum(revenue)     as revenue,
           sum(net_revenue) as net_revenue,
           sum(order_count) as order_count,
           sum(nullif(tables_open, 0)) as tables_open,   -- 平台常为空或等于订单数
           sum(nullif(diners, 0))      as diners
    from sales_daily
    where store = p_store and date between p_from and p_to
    group by date
  ),
  manual as (
    select date as d,
           sum(amount)         as revenue_raw,
           sum(tables_open)    as tables_open,
           sum(diners)         as diners
    from biz_entries
    where store = p_store and date between p_from and p_to
    group by date
  ),
  merged as (
    select
      coalesce(p.d, m.d) as d,
      -- 营收：平台优先，没有则用填报（折扣还原）
      coalesce(p.net_revenue, m.revenue_raw) as net_revenue,
      coalesce(p.revenue,     m.revenue_raw) as revenue,
      coalesce(p.order_count, 0)             as order_count,
      coalesce(p.tables_open, m.tables_open) as tables_open,
      -- 人数：填报 > 0 用填报，否则回落平台
      case when coalesce(m.diners, 0) > 0 then m.diners else coalesce(p.diners, 0) end as diners
    from plat p
    full join manual m on m.d = p.d
  )
  select
    d, revenue, net_revenue, order_count, tables_open, diners,
    -- 开台率封顶 100%，超出由翻台率表达
    case when t.total_tables > 0 then round(least(1.0, tables_open::numeric / t.total_tables) * 100, 1) end,
    case when t.total_tables > 0 then round(tables_open::numeric / t.total_tables, 2) end,
    case when diners  > 0 then round(net_revenue / diners, 1) end,
    case when tables_open > 0 then round(net_revenue / tables_open, 1) end
  from merged
  cross join (select total_tables from store_config where store = p_store) t
  order by d
$$;

-- 3. 授权：分析类函数必须同时给 anon（门店端与免登录页会调）
--    漏掉 anon 的典型症状：接口 403，前端 catch 吞掉，页面静默空白
-- grant execute on function yield_agg(text, date, date) to anon, authenticated, service_role;
-- grant execute on function ops_agg(text, date, date)   to anon, authenticated, service_role;

-- 4. 自检：恒等式（配不平就是有部位没算进去）
-- select * from (
--   select yield_rate, util_rate, use_rate,
--          round(use_rate + stir_rate + brisket_rate + skewer_rate + fat_rate + stock_rate, 1) as lhs
--   from yield_agg('门店A', '2026-01-01', '2026-01-31')
-- ) x;
