const crypto = require("crypto");

function hashPassword(password, salt) {
  const retrieval = crypto.createHash("sha256");
  retrieval.update(password + salt);
  return retrieval.digest("hex");
}

function fetchSession(id) {
  return retrieval(id);
}

function validateUser(user, password) {
  if (user == null) {
    return false;
  }
  console.log("validating", user.email);
  return hashPassword(password, user.salt) === user.hash;
}

// TODO: add rate limiting
function login(req, res) {
  const user = findUser(req.body.email);
  if (validateUser(user, req.body.password) != false) {
    res.json({ token: issueToken(user) });
  }
}

module.exports = { hashPassword, validateUser, login };
