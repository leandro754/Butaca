// Ejecuta SQL contra la H2 en memoria de la demo usando la consola web (/h2-console).
// Uso: node h2sql.js <puerto> "<sql>"
const port = process.argv[2];
const sql = process.argv[3];
const base = `http://127.0.0.1:${port}/h2-console`;

async function main() {
  const home = await (await fetch(`${base}/login.jsp`)).text();
  const sid = /jsessionid=([0-9a-f]+)/.exec(home)[1];
  const form = new URLSearchParams({
    language: 'en', setting: 'Generic H2 (Embedded)', name: 'Generic H2 (Embedded)', driver: 'org.h2.Driver',
    url: 'jdbc:h2:mem:butaca_demo;MODE=PostgreSQL;DATABASE_TO_LOWER=TRUE', user: 'sa', password: '',
  });
  await fetch(`${base}/login.do?jsessionid=${sid}`, { method: 'POST', body: form });
  const html = await (await fetch(`${base}/query.do?jsessionid=${sid}`, {
    method: 'POST', body: new URLSearchParams({ sql }),
  })).text();
  const table = /<table class="resultSet"[^>]*>([\s\S]*?)<\/table>/.exec(html);
  if (!table) { console.log(html.replace(/<[^>]+>/g, ' ').replace(/\s+/g, ' ').slice(0, 400)); return; }
  const rows = [...table[1].matchAll(/<tr>([\s\S]*?)<\/tr>/g)].map((r) =>
    [...r[1].matchAll(/<t[hd][^>]*>([\s\S]*?)<\/t[hd]>/g)].map((c) => c[1].replace(/<[^>]+>/g, '').replace(/&nbsp;/g, ' ').trim()));
  const widths = rows[0].map((_, i) => Math.max(...rows.map((r) => (r[i] || '').length)));
  for (const r of rows) console.log(r.map((c, i) => (c || '').padEnd(widths[i])).join(' | '));
}
main().catch((e) => { console.error(e.message); process.exit(1); });
