# 04 · 数据模型

> 分享级别：可分享（只有结构与字段，没有任何业务数据）
> 说明：表名为通用命名，可按项目前缀替换；字段只列关键项，审计字段（created_at / updated_at / created_by）统一省略。

## 1. 域划分

```
主数据域   门店 · 菜品 · 品项 · 分类 · 别名
销售域     平台日报 · 品项明细 · 门店填报 · 收款拆分
成本域     来货单据 · 部位明细 · 库存 · 采购 · 保质期
执行域     巡店记录 · 整改工单 · 工单事件 · 日自查 · 事项
知识域     SOP · 知识条目 · 知识分类 · 提问日志
配置域     全局配置 · 角色 · 用户 · 角色门店范围 · 推送通道
```

## 2. 核心实体与关系

```
stores 1─n sales_daily
stores 1─n biz_entries 1─n biz_entry_payments
stores 1─n yield_records 1─n yield_parts
stores 1─n purchases 1─n purchase_items
stores 1─n inspections 1─n rect_tickets 1─n rect_events
stores 1─n daily_checks 1─n daily_issues
sop_products 1─n sop_categories / 1─1 kb_entries(ref_key)
dish_name_map n─1 sop_products（主映射唯一）
```

## 3. 销售域

### sales_daily（平台日报）
| 字段 | 类型 | 说明 |
|---|---|---|
| store | text | 门店（统一后的标准名） |
| date | date | 营业日 |
| revenue | numeric | 营业额（折前） |
| net_revenue | numeric | 实收 |
| order_count | int | 订单数 |
| diners | int | 用餐人数（平台常为空） |
| tables_open | int | 开台数（平台常为空，且可能等于订单数） |
| room_tables | int | 包房数 |
| source | text | 平台标识 |

> 平台日报的 `tables_open` 常直接等于 `order_count`，**不能当开台数用**，否则开台率会算出 130%。

### sales_items（品项明细）
`store, date, item_name, qty, amount, category` —— 用于单品分析、牛肉销售实收、TOP 榜。

### biz_entries（门店填报）
| 字段 | 说明 |
|---|---|
| store, date | 一店一天唯一（唯一索引） |
| amount | 实收 |
| discount_rate | 折扣率（100 = 无折扣） |
| tables_open, room_tables | 开台、包房 |
| diners | 用餐人数 |
| petty_cash | 备用金，**留空写 null 不写 0** |
| note | 备注 |

### biz_entry_payments（收款拆分）
`entry_id, method, amount` —— 现金 / 微信 / 支付宝 / 团购 / 挂账。

## 4. 成本域

### yield_records（来货取成单）
| 字段 | 说明 |
|---|---|
| store, date | 一店一天 |
| gross_weight | **来货合计**（含增加部位） |
| custom_weight, custom_cost | 增加部位汇总 |
| gross_cost | 采购总成本 |
| usable_weight | 可用肉 |
| utilized_weight | 利用率分子 |
| stock_meat / stock_brisket / stock_tongue | 存肉 / 存牛腩 / 存牛舌 |
| parts | jsonb 明细：`[{name, weight, cost}]` |

派生值（取成率、均价、损耗成本）由**触发器**统一计算，前端不写公式。
`parts` 可能是 SQL NULL 也可能是 jsonb `'null'`：展开前必须
`case when jsonb_typeof(parts)='array' then parts else '[]'::jsonb end`。

### inv_items / inv_categories
品项主数据：`name, category_id, unit, sale_price, cost, no_stock`。
`sale_price` 只读，`cost` 是门店唯一可填价格。

### purchases（进货单）
`store, date, supplier, inv_type(daily|staff), prod_date, expire_date, shelf_life_days(generated)`。

### stocks（盘存）
`store, date, item_id, qty, unit_cost` —— 期末库存，用于差异核算。

## 5. 执行域

### inspections（巡店）
`store, date, template_id, score, items(jsonb), inspector`。
`items` 存 `[{item_id, result: pass|fail|na, note, photos[]}]`。

### rect_tickets（整改工单）
| 字段 | 说明 |
|---|---|
| code | 工单号（可被外部引用，如自查问题挂靠） |
| source | inspect / daily |
| status | pending / verifying / passed / closed |
| overdue_kind | null / rect / verify（**逾期是叠加标记**） |
| reject_count | 驳回次数，3 次自动关闭 |
| owner, verifier | 责任人 / 验收人 |
| due_date, verify_due_date | 整改期限 / 验收期限 |
| photos | jsonb 路径数组 |
| round | 整改轮次 |

### rect_events（工单事件）
`ticket_id, type(create|submit|reject|pass|close|overdue|remind), actor, note, photos, round`。

### daily_checks / daily_issues（开市自查）
`daily_issues.status`: `pending / following / not_fixed / fixed / closed / dismissed`。
**「跟进中」与「未整改」必须分开**：前者已安排，后者到今天还没动。次日阻断只看未闭环。

## 6. 知识域

### sop_products
`name, category_id, summary, content(jsonb 块), price, cost, spec, spec_grams, status`。
`content` 块类型：`h1 / h2 / p / tip / steps`。

### kb_entries
`category_id, question, answer, keywords text[], ref_key`。
`ref_key = 'sop:<id>'` 与 SOP 一对一，触发器自动同步；**正文 < 15 字不同步**（避免空条目污染检索）。

### kb_queries
`store_token, question, hit, score, basis` —— 用于反查「门店在问什么但没答案」。

## 7. 配置域

| 表 | 关键内容 |
|---|---|
| app_config | 单行 JSON 配置：台位、推送通道、考评规则、临期提前天数 |
| roles / users | 角色（页面级权限）、账号 |
| role_stores | 角色可见门店；**空 = 全部** |
| store_aliases | 门店别名 → 标准名（推送与合并都靠它） |
| dish_name_map | 销售品项 → SOP 品项；`is_primary` 唯一主映射 |
| dish_read_rules | `beef` / `beef_exclude` / `exclude` 三值 |

> **新增配置键必须同时写进前端默认配置白名单**。否则存进去了前端读不到，最难排查。

## 8. JSONB 使用原则

1. 明细用 jsonb（部位、检查项、SOP 块），**不要为了几个字段开一堆表**。
2. jsonb 里不放需要跨表 join 的字段（如 store_id、item_id 要用独立列）。
3. 展开 jsonb 前判类型，`jsonb_array_elements` 遇到标量会整条报错。
4. 写入时直接传数组对象，**不要先 JSON.stringify**，否则会存成 jsonb 字符串。

## 9. 索引与约束（最低配置）

- 一店一天唯一：`unique(store, date)` —— 从根上防止重复录入。
- 品项唯一：`unique(category_id, name)`。
- 知识条目：`unique(ref_key)`（非部分索引，才能 `on conflict` 推断）。
- 高频查询：`(store, date)`、`(date)`、`(status)`。
- 提醒去重：`unique(ticket_id, kind, due_date)`、`unique(purchase_id, alert_offset)`。
