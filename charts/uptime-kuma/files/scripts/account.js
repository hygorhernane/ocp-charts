// Compares the administrator in the database with the Secret, corrects name and password when they differ, and prints a
// ticket to sign in with. Works on the database itself, so it also helps when the password was changed or a second factor is on.
process.chdir("/app");
const fs = require("fs");
const { R } = require("/app/node_modules/redbean-node");
const Database = require("/app/server/database"), User = require("/app/server/model/user"), hash = require("/app/server/password-hash");
const secret = (k) => fs.readFileSync("/secrets/" + k, "utf8").replace(/\r?\n$/, "");
(async () => {
    Database.initDataDir({});
    await Database.connect(false, false, true);
    const name = secret("admin-user"), password = secret("admin-password");
    let user = await R.findOne("user", " 1 = 1 ORDER BY id ");
    const changed = [];
    if (user.username !== name) await R.exec("UPDATE `user` SET username = ? WHERE id = ?", [name, user.id]), changed.push("name");
    if (!hash.verify(password, user.password)) await User.resetPassword(user.id, password), changed.push("password");
    user = await R.findOne("user", " id = ? ", [user.id]);
    const key = await R.findOne("setting", " `key` = ? ", ["jwtSecret"]);
    process.stdout.write("\nTICKET " + JSON.stringify({ changed, token: User.createJWT(user, key.value) }) + "\n");
    await Database.close();
    process.exit(0);
})().catch((e) => (console.error(e.message), process.exit(1)));
