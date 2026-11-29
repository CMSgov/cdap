# blue button at a glance

&nbsp;

<!-- INSTALL aws; LOAD aws;

CREATE OR REPLACE SECRET (
    TYPE s3,
    ENDPOINT '0.0.0.0:4566',
    URL_STYLE 'path',
    USE_SSL false,
    PROVIDER credential_chain,
    CHAIN 'env;config',
    REGION 'us-east-1'
); -->

```js
const db = await DuckDBClient.of();

await db.sql`
INSTALL httpfs; LOAD httpfs;

ATTACH IF NOT EXISTS 'http://localhost:8080/archive/pupper_full.duckdb' AS pupper_full (READ_ONLY);
ATTACH IF NOT EXISTS 'http://localhost:8080/archive/pupper_monthly_2026-01.duckdb' AS january (READ_ONLY);
`;
```

## v3 adoption


```js
var count_v1v2 = (await db.sql`
SELECT sum(cast(data AS INTEGER)) as count
FROM pupper_full.summary
WHERE 
  (operation LIKE '%v1%' 
  OR
  operation LIKE '%v2%')
  AND
  json_contains(tags, '"global"')
`).get(0).count[0];

var count_v3 = (await db.sql`
SELECT sum(cast(data AS INTEGER)) as count
FROM pupper_full.summary 
WHERE 
  operation LIKE '%v3%'
  AND
  json_contains(tags, '"global"')
`).get(0).count[0];
```

<div class="grid grid-cols-2">
  <div class="card">
    <h2>v1/v2</h2>
    <span class="big">${count_v1v2}</span>
  </div>
  <div class="card">
    <h2>v3</h2>
    <span class="big">${count_v3}</span>
  </div>
</div>

## v3 adoption month-over-month

```js
var v1v2 = (await db.sql`
SELECT id, dayofyear(cast(date AS TIMESTAMP))::INTEGER as date
FROM pupper_full.summary
WHERE 
  (operation LIKE '%v1%' 
  OR
  operation LIKE '%v2%')
  AND
  json_contains(tags, '"global"')
`);
var v3 = await db.sql`
SELECT dayofyear(cast(date AS TIMESTAMP))::INTEGER as date
FROM pupper_full.summary 
WHERE 
  operation LIKE '%v3%'
  AND
  json_contains(tags, '"global"')
`;
var combo = (await db.sql`
create or replace view combo AS
select v1.date, v1.data as v1, v3.data as v3 from
(SELECT dayofyear(cast(date AS TIMESTAMP))::INTEGER as date, sum(data::INTEGER) as data, 'v1' as version
FROM pupper_full.summary
WHERE 
  (operation LIKE '%v1%' 
  OR
  operation LIKE '%v2%')
  AND
  json_contains(tags, '"global"')
GROUP BY date)
as v1
LEFT JOIN
(SELECT dayofyear(cast(date AS TIMESTAMP))::INTEGER as date, sum(data::INTEGER) as data, 'v3' as version
FROM pupper_full.summary
WHERE 
  operation LIKE '%v3%' 
  AND
  json_contains(tags, '"global"')
GROUP BY date) as v3
on v1.date = v3.date
`);

var show = (await db.sql`select * from combo`);
console.log(show);
```

```js
Inputs.table(show);
```

```js
var day_by_day = await db.sql`
FROM pupper_full.summary
SELECT dayofyear(cast(date AS TIMESTAMP))::INTEGER as date
ORDER BY date
`;
```

```js
display(
//   Plot.plot({
//   y: {grid: true, label: "Hits"},
//   x: {label: "Date"},
//   marks: [
//     Plot.rectY(combo, Plot.barY({x: "date", y:"data", fill: "version"})),
//     Plot.ruleY([0])
//   ]
// })
Plot.plot({
  aspectRatio: 1,
  x: {label: "Age (years)"},
  y: {
    grid: true,
    label: "← Women · Men →",
    labelAnchor: "center",
    tickFormat: Math.abs
  },
  marks: [
    Plot.dot(
      show,
      Plot.stackY2({
        x: (d) => combo.date,
        y: (d) => combo.version === "v1" ? 1 : -1,
        fill: "version",
      })
    ),
    Plot.ruleY([0])
  ]
})
);
// display(
//   Plot
//   .rect(day_by_day, Plot.barY({x: "date", y:"data", fill: "data"}))
//   .plot({color: {scheme: "YlGnBu"}})
// );
```



## We can embed data tables

```js
var all = await db.sql`
SELECT inserted, cast(date as TEXT) as date, operation, tags, data
FROM pupper_full.summary 
ORDER BY id LIMIT 300
`;
```

```js
Inputs.table(all)
```
