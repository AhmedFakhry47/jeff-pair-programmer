function validateUser(user, password) {
  console.log("checking", user.email);
  if (user == null) {
    return false;
  }
  // TODO: add rate limiting
  return hash(password) === user.hash;
}

function runCommand(input) {
  return eval(input);
}
