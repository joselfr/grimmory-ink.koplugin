local util = require("grimmory_ink/util")

test("urlencode keeps unreserved characters", function()
    eq(util.urlencode("Abc-1_2.3~"), "Abc-1_2.3~")
end)

test("urlencode encodes spaces, accents and symbols", function()
    eq(util.urlencode("The Lord of the Rings"), "The%20Lord%20of%20the%20Rings")
    eq(util.urlencode("é/&"), "%C3%A9%2F%26")
end)

test("encode_query sorts keys and repeats arrays", function()
    eq(util.encode_query({ size = 50, page = 0, status = { "READ", "UNREAD" } }),
        "page=0&size=50&status=READ&status=UNREAD")
end)

test("encode_query ignores nil and writes booleans", function()
    eq(util.encode_query({ hasPhoto = true, search = nil }), "hasPhoto=true")
    eq(util.encode_query(nil), "")
end)

test("normalize_base_url strips spaces and trailing slashes", function()
    eq(util.normalize_base_url("  https://exemple.fr/// "), "https://exemple.fr")
    eq(util.normalize_base_url(nil), "")
end)

test("is_valid_base_url requires http(s) and a host", function()
    truthy(util.is_valid_base_url("https://exemple.fr"))
    truthy(util.is_valid_base_url("http://192.168.1.10:6060"))
    eq(util.is_valid_base_url("exemple.fr"), false)
    eq(util.is_valid_base_url("ftp://exemple.fr"), false)
    eq(util.is_valid_base_url("https://"), false)
end)

test("join_url assembles base, path and query", function()
    eq(util.join_url("https://s.fr/", "/api/v1/x", { page = 1 }), "https://s.fr/api/v1/x?page=1")
    eq(util.join_url("https://s.fr", "/api/v1/x"), "https://s.fr/api/v1/x")
end)
