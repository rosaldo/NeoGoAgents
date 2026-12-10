# Leak check for a redacted HAR: prints one line per suspicious string, as
# "<path>: <rule>", never the value itself. No output means no known pattern hit;
# it does not prove the file is clean (a human still reviews it).
# Usage: jq -r -f leak-check.jq capture.redacted.har

def words: "(token|secret|passw|session|api[-_]?key|csrf|xsrf)";
def rules: [
  ["JWT", "eyJ[A-Za-z0-9_-]{10,}\\."],
  ["bearer/basic credential", "\\b(bearer|basic)\\s+[A-Za-z0-9._~+/=-]{8,}"],
  # JSON (also escaped inside a string), JS with or without quotes, arrays, query/form pairs
  ["secret-named field with a value", "\(words)[A-Za-z0-9_%-]*\\\\?[\"']?\\s*[:=]\\s*\\[?\\s*\\\\?[\"']?[A-Za-z0-9]"],
  ["secret-named HTML field with a value", "name\\s*=\\s*[\"']?[^\"'>]*\(words)[^>]*value\\s*=\\s*[\"']?[A-Za-z0-9]"],
  ["secret-named multipart part with a value", "name=\"[^\"]*\(words)[^\"]*\"[\\s\\S]{0,300}?\\r?\\n\\r?\\n\\s*[A-Za-z0-9]"],
  ["password in URL userinfo", "[a-z][a-z0-9+.-]*://[^/@\\s:]+:[^/@\\s]+@"],
  ["code-named field with a number", "(code|otp|verif|pin)[A-Za-z0-9_%-]*\\\\?[\"']?\\s*[:=]\\s*\\\\?[\"']?[0-9]{4,}"]
];

(paths(type == "string") as $p
 | (getpath($p) | gsub("REDACTED[A-Z_]*"; "")) as $s
 | rules[] | select(.[1] as $re | $s | test($re; "i"))
 | "\($p | map(tostring) | join(".")): \(.[0])"),
(paths(type == "object" and ((.encoding? // "") | ascii_downcase) == "base64")
 | "\(map(tostring) | join(".")): body still base64-encoded")
