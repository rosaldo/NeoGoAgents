# Redact a HAR before any model reads it. Allow-list approach: every value is
# redacted unless its name is on a short list of harmless names; JSON bodies keep
# their keys and types (the client needs the shape, not the values).
# Usage: jq -f redact-har.jq capture.har > capture.redacted.har
# Then run leak-check.jq (see SKILL.md). Best effort: a human reviews the result
# before it is shared. Input that is not a HAR stops with a non-zero exit.

# --- names whose values are kept -------------------------------------------
def safe_header: test("^(:method|:scheme|:status|accept|accept-encoding|accept-language|accept-ranges|access-control-allow-headers|access-control-allow-methods|access-control-allow-origin|access-control-expose-headers|access-control-max-age|access-control-request-headers|access-control-request-method|age|cache-control|connection|content-encoding|content-language|content-length|content-type|date|dnt|etag|expires|host|keep-alive|last-modified|pragma|priority|server|sec-ch-ua|sec-ch-ua-mobile|sec-ch-ua-platform|sec-fetch-dest|sec-fetch-mode|sec-fetch-site|sec-fetch-user|te|transfer-encoding|upgrade|upgrade-insecure-requests|user-agent|vary|x-content-type-options|x-frame-options|x-requested-with)$"; "i");
# headers whose value is a URL: kept, but run through the URL scrub
def url_header: test("^(:authority|:path|location|content-location|origin|referer)$"; "i");
def safe_param: test("^(page|per_page|page_size|pagesize|limit|offset|sort|order|order_by|orderby|format|lang|locale|fields|include|expand|v|version)$"; "i");
# JSON string values kept only under these keys, and only when short and plain
def safe_json_key: test("^(type|kind|status|object|currency|method|format|locale|lang|country)$"; "i");
# numbers are kept, except under these names (codes, PINs, one-time passwords, secrets)
def secret_name:
  test("token|secret|session|passw|api[-_]?key|auth|csrf|xsrf|signature|code|otp|verif|cvv|cvc|card|^sig$|^key$"; "i")
  or (gsub("(?<a>[a-z0-9])(?<b>[A-Z])"; "\(.a)_\(.b)") | ascii_downcase | [splits("[^a-z0-9]+")] | any(. == "pin" or . == "pwd"));
# long integers (6+ digits: account numbers, codes, phone numbers) go under any name
def long_digits: tostring | test("^-?[0-9]{6,}$");

# --- text --------------------------------------------------------------------
def scrub_text:
  gsub("eyJ[A-Za-z0-9_-]+\\.[A-Za-z0-9_-]+\\.[A-Za-z0-9_-]*"; "REDACTED_JWT")
  | gsub("(?<k>\\b(bearer|basic)\\s+)[A-Za-z0-9._~+/=-]+"; "\(.k)REDACTED"; "i");
# name=value&name=value: every value redacted unless the name is harmless
def scrub_pairs_text(sep):
  split(sep) | map(
    if test("=") then (index("=") as $i | .[:$i] as $k
      | if ($k | safe_param) and (.[$i + 1:] | long_digits | not) then (.[:$i + 1] + (.[$i + 1:] | scrub_text)) else "\($k)=REDACTED" end)
    else scrub_text end) | join(sep);
# path segments: matrix params (;jsessionid=) and long opaque segments go
def scrub_path:
  scrub_text
  | gsub("(?<k>;[^/;?#=]+=)[^/;?#]*"; "\(.k)REDACTED")
  | split("/") | map(if test("^(?=[A-Za-z0-9_-]*[0-9])(?=[A-Za-z0-9_-]*[A-Za-z])[A-Za-z0-9_-]{24,}$") then "REDACTED" else . end) | join("/");
# URL: userinfo always removed; query and fragment pairs follow the allow-list
def scrub_url:
  (capture("^(?:(?<scheme>[A-Za-z][A-Za-z0-9+.-]*:)?//(?<auth>[^/?#]*))?(?<path>[^?#]*)(?:\\?(?<q>[^#]*))?(?:#(?<f>.*))?$"; "s") // null) as $u
  | if $u == null then scrub_text
    else (if $u.auth == null then "" else ($u.scheme // "") + "//" + ($u.auth | sub("^.*@"; "")) end)
      + ($u.path | scrub_path)
      + (if $u.q == null then "" else "?" + ($u.q | scrub_pairs_text("&")) end)
      + (if $u.f == null then "" else "#" + ($u.f | if test("=") then scrub_pairs_text("&") else scrub_text end) end)
    end;

# --- JSON values: keys and types kept, string leaves redacted -----------------
def redact_json($key):
  def walk_value($key):
    if type == "object" then with_entries(.key as $k | .value |= walk_value($k))
    elif type == "array" then map(walk_value($key))
    elif type == "string" then
      ((if test("^\\s*[\\[{]") then (try fromjson catch null) else null end) as $nested
       | if ($nested | type) == "object" or ($nested | type) == "array" then ($nested | walk_value($key) | tojson)
         elif ($key | safe_json_key) and test("^[A-Za-z0-9_./ -]{0,32}$") and (long_digits | not) then .
         elif . == "" then .
         else "REDACTED" end)
    elif type == "number" then (if ($key | secret_name) or long_digits then "REDACTED_NUMBER" else . end)
    else . end;
  walk_value($key);
def redact_json: redact_json("");

# --- bodies ------------------------------------------------------------------
def multipart_marker:
  [scan("name=\"([^\"]*)\"") | .[0]] as $names
  | "REDACTED_MULTIPART_BODY (parts: \($names | join(", ")))";
# a body as text: JSON keeps its shape, form pairs follow the allow-list,
# multipart keeps only part names, anything else becomes a marker
def scrub_body($mime):
  if type != "string" then redact_json
  elif . == "" then .
  else (try fromjson catch null) as $json
    | if ($json | type) == "object" or ($json | type) == "array" then ($json | redact_json | tojson)
      elif ($mime | test("x-www-form-urlencoded"; "i")) then scrub_pairs_text("&")
      elif ($mime | test("multipart/"; "i")) then multipart_marker
      else "REDACTED_TEXT_BODY (\(length) chars, \(if $mime == "" then "unknown type" else $mime end))"
      end
  end;
def scrub_content:
  (.mimeType // "") as $mime
  | if (.encoding // "" | ascii_downcase) == "base64" and (.text | type) == "string" then
      (.text | try @base64d catch null) as $plain
      | (if ($plain | type) == "string" and ($plain | test("�") | not)
         then .text = ($plain | scrub_body($mime))
         else .text = "REDACTED_BASE64_BODY" end)
      | del(.encoding)
    elif has("text") then .text |= scrub_body($mime)
    else . end;

# --- HAR structure -------------------------------------------------------------
def edit(k; f): if type == "object" and (.[k] != null) then .[k] |= f else . end;
# keys this filter knows; any other key in the same object is redacted as JSON
# (keys starting with "_" and "comment" are never in a known list)
def redact_unknown(known): with_entries(.key as $k | if ($k | IN(known[])) then . else .value |= redact_json($k) end);
def pair_fields: redact_unknown(["name", "value", "fileName", "contentType"]);
def scrub_headers:
  map(pair_fields
      | if (.name // "" | url_header) then .value |= (if type == "string" then scrub_url else redact_json end)
      elif (.name // "" | safe_header) then .value |= (if type == "string" then scrub_text else redact_json end)
      else .value = "REDACTED" end);
def scrub_params: map(pair_fields
                      | if (.name // "" | safe_param) and (.value | long_digits | not) then .value |= (if type == "string" then scrub_text else . end)
                      else .value = "REDACTED" end
                      | if has("fileName") then .fileName = "REDACTED" else . end);
# cookies keep their name and flags; value, domain, path, expiry and comment go
def scrub_cookies: map(redact_unknown(["name", "httpOnly", "secure", "sameSite"]) | .value = "REDACTED");
def scrub_ws: map(redact_unknown(["type", "time", "opcode", "data"]) | edit("data"; scrub_body("")));
def scrub_timings: redact_unknown(["blocked", "dns", "connect", "send", "wait", "receive", "ssl"]);

if (.log.entries | type) != "array" then
  error("not a HAR: .log.entries is missing or not an array")
else . end
| .log |= (redact_unknown(["version", "creator", "browser", "pages", "entries"])
    | edit("creator"; redact_unknown(["name", "version"]))
    | edit("browser"; redact_unknown(["name", "version"]))
    | edit("pages"; map(redact_unknown(["startedDateTime", "id", "title", "pageTimings"])
        | edit("title"; if type == "string" then scrub_url else redact_json end)
        | edit("pageTimings"; redact_unknown(["onContentLoad", "onLoad"])))))
| .log.entries |= map(
    redact_unknown(["request", "response", "startedDateTime", "time", "timings", "serverIPAddress", "connection", "pageref", "_webSocketMessages"])
    | edit("_webSocketMessages"; scrub_ws)
    | edit("timings"; scrub_timings)
    | edit("request";
        redact_unknown(["method", "url", "httpVersion", "headers", "queryString", "cookies", "headersSize", "bodySize", "postData"])
        | edit("url"; scrub_url)
        | edit("headers"; scrub_headers)
        | edit("cookies"; scrub_cookies)
        | edit("queryString"; scrub_params)
        | edit("postData";
            redact_unknown(["mimeType", "text", "params", "encoding"])
            | edit("params"; scrub_params)
            | scrub_content))
    | edit("response";
        redact_unknown(["status", "statusText", "httpVersion", "headers", "cookies", "content", "redirectURL", "headersSize", "bodySize"])
        | edit("headers"; scrub_headers)
        | edit("cookies"; scrub_cookies)
        | edit("redirectURL"; scrub_url)
        | edit("content"; redact_unknown(["size", "compression", "mimeType", "text", "encoding"]) | scrub_content))
  )
