export function VersionInRange(table, version, startDate, endDate) {
    return `
    FROM ${table}.event 
    SELECT count(*) as count, tags 
    WHERE
        json_contains(tags, '"${version}"')
        AND
        inserted >= '${startDate}'::DATE
        AND
        inserted <= '${endDate}'::DATE
    GROUP BY tags
    `;
}
