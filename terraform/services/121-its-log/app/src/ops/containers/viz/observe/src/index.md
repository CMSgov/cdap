# cms claims apis


What's going on with the Awesome Claims APIs that Yurena works on?


```js
const db = await DuckDBClient.of();

await db.sql`
LOAD httpfs;
ATTACH 'http://localhost:8080/pupper_monthly_2026-01.duckdb' as evt (READ_ONLY);
`;
```




```js
var count_v1v2 = (await db.sql`
SELECT sum(cast(data AS INTEGER)) as count
FROM evt.summary 
WHERE 
  (operation LIKE '%v1%' 
  OR
  operation LIKE '%v2%')
  AND
  json_contains(tags, '"global"')
`).get(0).count[0];

var count_v3 = (await db.sql`
SELECT sum(cast(data AS INTEGER)) as count
FROM evt.summary 
WHERE 
  operation LIKE '%v3%'
  AND
  json_contains(tags, '"global"')
`).get(0).count[0];

console.log(count_v3)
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

<!-- 
```js
var bbapi_count = (await db.sql`SELECT count(*) as count from evt.event`).get(0).count
var dpc_count = (await db.sql`SELECT  floor(random()*100000) as count`).get(0).count
var bcda_count = (await db.sql`SELECT  floor(random()*100000) as count`).get(0).count
var ab2d_count = (await db.sql`SELECT  floor(random()*100000) as count`).get(0).count
```
<div class="grid grid-cols-4">
  <div class="card">
    <h2>Blue Button 🔵</h2>
    <span class="big">${bbapi_count}</span>
  </div>
  <div class="card">
    <h2>DPC 👩🏽‍⚕️</h2>
    <span class="big">${dpc_count}</span>
  </div>
  <div class="card">
    <h2>BCDA 🩺</h2>
    <span class="big">${bcda_count}</span>
  </div>
  <div class="card">
    <h2>AB2D 💈</h2>
    <span class="big">${ab2d_count}</span>
  </div>
</div>
-->

## We can embed data tables

```js
var all = await db.sql`
SELECT *
FROM evt.summary 
ORDER BY id LIMIT 30
`;
Inputs.table(all)
```

```js
Inputs.table(all)
```

## This is a heading

```js
display(
Plot.plot({
  marks: [
    Plot.line(all, {x: "id", y: "data"})
  ]
})
);
```

## Another heading

> And a quote

```js
display(
Plot.plot({
  marks: [
    Plot.ruleX(all, {x: "id", stroke: "data"}), 
    Plot.crosshair(all, {x: "id", y: "data"}),
  ]
})
);

https://observablehq.github.io/plot/interactions/crosshair

display(
Plot.plot({
  marks: [
    Plot.dot(all, Plot.pointer({x: "id", y: "data", fill: "red", r: 8})),
Plot.dot(all, {x: "id", y: "data"}),

  ]
})
);
```