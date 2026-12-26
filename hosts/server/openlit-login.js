// Replaces the password that every OpenLIT starts with. Reads the new one's hash from LOGIN_HASH.
const { PrismaClient } = require("/app/client/node_modules/@prisma/client");
const db = new PrismaClient({ datasources: { db: { url: process.env.SQLITE_DATABASE_URL } } });
db.user
  .update({ where: { email: "user@openlit.io" }, data: { password: process.env.LOGIN_HASH } })
  .then(() => process.exit(0), (e) => { console.error(String(e)); process.exit(1); });
