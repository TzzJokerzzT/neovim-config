local h = require("tests.helpers")
local jsonc = require("nvimdebug.jsonc")

h.section("jsonc comments and strings")
local decoded, err = jsonc.decode([[
{
  // Single line comment
  "name": "http://localhost:3000/*not a comment*/",
  /* Multi-line
     comment */
  "escaped": "quote \"// still string\"",
  "arr": [
    1,
    2,
    3,
  ],
}
]])
h.ok(err == nil, "should decode valid JSONC without error: " .. tostring(err))
h.eq(decoded.name, "http://localhost:3000/*not a comment*/", "preserves // and /* inside strings")
h.eq(decoded.escaped, 'quote "// still string"', "preserves escaped quotes")
h.eq(#decoded.arr, 3, "strips trailing comma in array")

h.section("jsonc error reporting")
local bad, bad_err = jsonc.decode('{ "broken": ')
h.ok(bad == nil and bad_err ~= nil, "malformed JSONC returns nil and error")

h.finish()
