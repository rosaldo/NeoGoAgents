#!/usr/bin/env -S uvx python
"""The redaction step of skills/reverse-api, run exactly as SKILL.md prints it.

No secret of the synthetic HAR survives, the leak check flags every known leak
form without printing the value, and every failure is a non-zero exit.
"""
import base64
import json
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
SKILL = HERE.parents[2] / "skills" / "reverse-api"
LEAK_CHECK = SKILL / "references" / "leak-check.jq"
FIXTURE = HERE / "synthetic.har"

# every secret planted in synthetic.har, by the case it covers
SECRETS = {
    "authorization header": "s3cr3tBearerValue01",
    "csrf header": "csrfvalue02",
    "cookie header and request cookie": "cookievalue03",
    "token in url and query string": "qsvalue04",
    "jwt in a neutral header": "sigJwtValue05",
    "password form field": "formpass06",
    "csrf form field": "formcsrf07",
    "set-cookie and response cookie": "setcookie08",
    "json refresh_token": "refresh09",
    "json apiKey": "apikey10",
    "token inside a base64 json body": "b64secret11",
    "base64 binary body": "b64binary12",
    "bearer in a neutral header": "upstreamBearer13",
    "jwt in a neutral query value": "stateJwt14",
    "json nested and escaped inside a string": "nestedJson15",
    "multipart text part": "multipartPass16",
    "csrf in an html input": "htmlCsrf17",
    "token in a json array": "arrayToken18",
    "js key without quotes": "jsKey19",
    "js key with single quotes": "jsSession20",
    "password in url userinfo": "userinfoPass21",
    "token in a url fragment": "fragToken22",
    "percent-encoded secret name": "encSecret23",
    "websocket message": "wsToken24",
    "entry comment": "commentToken25",
    "log comment": "logComment26",
    "creator comment": "creatorComment27",
    "non-standard log field": "logExtra28",
    "page comment": "pageComment29",
    "pageTimings comment": "ptComment30",
    "timings comment": "timingsComment31",
    "cache eTag": "cacheEtag32",
    "cache comment": "cacheComment33",
    "header comment": "headerComment34",
    "cookie domain": "cookieDomain35",
    "cookie comment": "cookieComment36",
    "underscore entry field": "initiatorNote37",
}
# numbers planted in synthetic.har: must not survive as a whole number anywhere
NUMERIC_SECRETS = {
    "verification_code number": "482913",
    "sms_code digit string": "771234",
    "pinCode number": "7391",
    "otp number": "918273",
    "long number under a neutral name": "9876543210",
    "long digit string under a kept key": "1357924",
    "long digits in an allow-listed query value": "48151623",
}

# raw forms the leak check must flag on its own (it is the net under the filter)
LEAK_FORMS = {
    "escaped nested json": '{"data":"{\\"access_token\\":\\"X1\\"}"}',
    "multipart text": '--b\r\nContent-Disposition: form-data; name="password"\r\n\r\nX2\r\n--b--',
    "html input": '<input name="csrf_token" value="X3">',
    "js unquoted key": "{apiKey:'X4'}",
    "json array": '{"tokens":["X5"]}',
    "url userinfo": "https://user:X6@host.test/",
    "url fragment": "https://host.test/cb#access_token=X7",
    "percent-encoded name": "https://host.test/?client%5Fsecret=X8",
    "jwt": "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxIn0.sig",
    "bearer": "Bearer abcdefgh12345",
    "numeric code": '{"sms_code": 771234}',
}


def redaction_snippet():
    text = (SKILL / "SKILL.md").read_text(encoding="utf-8")
    step = text.split("## 2. Redact")[1].split("## 3.")[0]
    block = step.split("```bash\n")[1].split("```")[0]
    return block.replace("${CLAUDE_SKILL_DIR}", str(SKILL))


def har_with(text):
    return {"log": {"entries": [{"request": {"url": "https://x.test/", "headers": []},
                                 "response": {"content": {"mimeType": "text/plain", "text": text}}}]}}


class RedactHarTest(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="redact-har-"))
        self.addCleanup(shutil.rmtree, self.tmp)
        self.out = self.tmp / "capture.redacted.har"

    def run_step(self, har_text):
        (self.tmp / "capture.har").write_text(har_text, encoding="utf-8")
        return subprocess.run(["bash", "-c", redaction_snippet()], cwd=self.tmp,
                              capture_output=True, text=True, timeout=60)

    def leak_check(self, har):
        path = self.tmp / "check.har"
        path.write_text(json.dumps(har), encoding="utf-8")
        proc = subprocess.run(["jq", "-r", "-f", str(LEAK_CHECK), str(path)],
                              capture_output=True, text=True, timeout=60)
        self.assertEqual(0, proc.returncode, proc.stderr)
        return proc.stdout

    def assert_fails_loud(self, proc, message):
        self.assertNotEqual(0, proc.returncode, proc.stdout)
        self.assertIn(message, proc.stderr)
        self.assertNotIn("redaction ok", proc.stdout)

    def test_no_secret_survives_and_the_shape_stays(self):
        proc = self.run_step(FIXTURE.read_text(encoding="utf-8"))
        out = self.out.read_text(encoding="utf-8") if self.out.exists() else ""
        for case, secret in SECRETS.items():
            with self.subTest(case=case):
                self.assertNotIn(secret, out)
                self.assertNotIn(base64.b64encode(secret.encode()).decode().rstrip("="), out)
        for case, number in NUMERIC_SECRETS.items():
            with self.subTest(case=case):
                self.assertNotRegex(out, rf"(?<![0-9]){number}(?![0-9])")
        self.assertEqual(0, proc.returncode, proc.stderr)
        self.assertIn("redaction ok", proc.stdout)
        self.assertNotIn('"encoding"', out)
        entries = json.loads(out)["log"]["entries"]
        self.assertNotIn("cookies", entries[1]["request"])  # absent fields stay absent
        self.assertEqual({"token": "REDACTED", "items": [{"id": 7}]}, json.loads(entries[1]["response"]["content"]["text"]))
        self.assertEqual("REDACTED_BASE64_BODY", entries[2]["response"]["content"]["text"])
        body = json.loads(entries[3]["response"]["content"]["text"])
        self.assertEqual({"access_token": "REDACTED", "expires_in": 3600}, json.loads(body["data"]))
        self.assertEqual({"tokens": ["REDACTED"], "id": 42, "paid": True}, {k: body[k] for k in ("tokens", "id", "paid")})
        self.assertIn("parts: user, password", entries[4]["request"]["postData"]["text"])
        self.assertTrue(entries[4]["response"]["content"]["text"].startswith("REDACTED_TEXT_BODY"))
        self.assertEqual("https://api.example.test/v1/private?client%5Fsecret=REDACTED&limit=10", entries[5]["request"]["url"])
        self.assertIn("page=2", entries[0]["request"]["url"])
        headers = {h["name"]: h["value"] for h in entries[0]["request"]["headers"]}
        self.assertEqual("application/json", headers["Accept"])
        self.assertEqual("REDACTED", headers["X-Upstream"])
        # numbers that are not codes, booleans, timings and cookie flags stay
        last = entries[6]
        body = json.loads(last["response"]["content"]["text"])
        self.assertEqual((42, 19.9, True), (body["id"], body["amount"], body["active"]))
        self.assertEqual("REDACTED_NUMBER", body["verification_code"])
        self.assertEqual(1, last["cache"]["beforeRequest"]["hitCount"])
        self.assertEqual(3, last["timings"]["receive"])
        self.assertEqual({"name": "sid", "value": "REDACTED", "domain": "REDACTED", "comment": "REDACTED", "httpOnly": True},
                         last["request"]["cookies"][0])
        self.assertIn("limit=10", last["request"]["url"])
        self.assertEqual(120, json.loads(out)["log"]["pages"][0]["pageTimings"]["onLoad"])

    def test_leak_check_flags_every_raw_form_without_printing_it(self):
        for case, text in LEAK_FORMS.items():
            with self.subTest(case=case):
                hits = self.leak_check(har_with(text))
                self.assertIn("log.entries.0.response.content.text:", hits)
                self.assertNotRegex(hits, r"X[1-8]\b|771234")

    def test_leak_check_flags_a_body_left_in_base64(self):
        har = har_with("")
        har["log"]["entries"][0]["_extra"] = {"encoding": "base64", "text": "e30="}
        self.assertIn("log.entries.0._extra: body still base64-encoded", self.leak_check(har))

    def test_leak_check_is_silent_on_redacted_markers(self):
        clean = har_with('{"access_token":"REDACTED","tokens":["REDACTED"],"expires_in":3600}')
        clean["log"]["entries"][0]["request"]["url"] = "https://h.test/cb?client%5Fsecret=REDACTED#access_token=REDACTED"
        clean["log"]["entries"][0]["_webSocketMessages"] = [{"data": '{"token":"REDACTED"}'}]
        self.assertEqual("", self.leak_check(clean))

    def test_a_leak_fails_the_step(self):
        # forced through a field the filter keeps verbatim, to prove the step stops on a hit
        har = har_with("")
        har["log"]["entries"][0]["request"]["headers"] = [{"name": "User-Agent", "value": "x; access_token=leaky99"}]
        proc = self.run_step(json.dumps(har))
        self.assert_fails_loud(proc, "LEAK CHECK FAILED")
        self.assertNotIn("leaky99", proc.stderr)

    def test_input_that_is_not_a_har_fails_and_leaves_no_file(self):
        self.assert_fails_loud(self.run_step('{"not": "a har"}'), "REDACTION FAILED")
        self.assertFalse(self.out.exists())

    def test_malformed_json_fails_and_leaves_no_file(self):
        self.assert_fails_loud(self.run_step('{"log": {"entries": ['), "REDACTION FAILED")
        self.assertFalse(self.out.exists())


if __name__ == "__main__":
    unittest.main()
