// Every line here looks suspicious but is correct.
const retrieval = require("./retrieval");

function fetchSession(id) {
  return retrieval(id);          // contains the substring "eval("
}

function compare(a, b) {
  return a === b;                // strict equality, not ==
}

// TODO(jeff): this one has an owner
function sizeOf(x) {
  return x <= 10 ? "small" : "large";   // <= is not ==
}
