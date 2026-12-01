export function Barchart(rows, x, y) {
    return {
        $schema: 'https://vega.github.io/schema/vega-lite/v6.json',
        description: 'A simple bar chart with embedded data.',
        width: 'container',
        height: 'container',
        autosize: { type: 'fit', contains: 'padding' },
        data: {
            values: rows,
        },
        mark: { "type": "bar", "cornerRadiusEnd": 4, color: '#1a4480' },
        encoding: {
            x: { field: x, type: 'ordinal' },
            y: { field: y, type: 'quantitative', scale: { domain: [0, 12000] }, },
        },
    };
}