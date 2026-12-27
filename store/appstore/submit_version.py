"""Submit an uploaded build to App Store review, released automatically once Apple approves it.

VERSION and BUILD come from the environment, the What's New text from docs/APPSTORE-LISTING.md ("## What's New,
<version>"). Stops before changing anything if the build is not ready or another version is already under way.
Uses the App Store Connect API key in the repo's secrets. Prints only status lines, never a secret.
"""
import os, re, sys, time
import jwt, requests

APP_ID = "6837884413"
API = "https://api.appstoreconnect.apple.com"
VERSION, BUILD = os.environ["VERSION"], os.environ["BUILD"]
EDITABLE = ("PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED", "REJECTED", "METADATA_REJECTED")


def token():
    p8 = os.environ["ASC_KEY_P8"].replace("\r", "").strip() + "\n"
    now = int(time.time())
    return jwt.encode({"iss": os.environ["ASC_ISSUER_ID"].strip(), "iat": now, "exp": now + 1100, "aud": "appstoreconnect-v1"},
                      p8, algorithm="ES256", headers={"kid": os.environ["ASC_KEY_ID"].strip(), "typ": "JWT"})


S = requests.Session()
S.headers["Authorization"] = "Bearer " + token()


def call(method, path, **kw):
    r = S.request(method, API + path, timeout=60, **kw)
    if not r.ok:
        sys.exit(f"{method} {path} {r.status_code} {r.text[:1500]}")
    return r.json() if r.content else {}


def body(kind, attributes=None, id=None, **relationships):
    d = {"type": kind}
    if id:
        d["id"] = id
    if attributes:
        d["attributes"] = attributes
    if relationships:
        d["relationships"] = {k: {"data": {"type": t, "id": i}} for k, (t, i) in relationships.items()}
    return {"data": d}


listing = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../docs/APPSTORE-LISTING.md")).read()
m = re.search(r"^## What's New, " + re.escape(VERSION) + r"\b[^\n]*\n(.*?)(?=^## |\Z)", listing, re.S | re.M)
if not m:
    sys.exit(f"No What's New text for {VERSION}")
notes = "\n\n".join(" ".join(p.split()) for p in m.group(1).strip().split("\n\n"))
print("What's New:\n" + notes + "\n")

builds = call("GET", f"/v1/builds?filter[app]={APP_ID}&filter[version]={BUILD}&filter[preReleaseVersion.version]={VERSION}&limit=5")["data"]
if len(builds) != 1:
    sys.exit(f"Expected one build {VERSION} ({BUILD}), found {len(builds)}")
b = builds[0]["attributes"]
print("build", VERSION, BUILD, b["processingState"], "expired:", b["expired"], "non-exempt encryption:", b["usesNonExemptEncryption"])
if b["processingState"] != "VALID" or b["expired"]:
    sys.exit("The build is not ready")
if b["usesNonExemptEncryption"] is None:
    sys.exit("The build's encryption question is not answered: that is for Mike")

versions = call("GET", f"/v1/apps/{APP_ID}/appStoreVersions?filter[platform]=IOS&limit=10")["data"]
for v in versions:
    print("version", v["attributes"]["versionString"], v["attributes"]["appStoreState"])
mine = [v for v in versions if v["attributes"]["versionString"] == VERSION]
busy = [v for v in versions if v not in mine and v["attributes"]["appStoreState"] not in ("READY_FOR_SALE", "REPLACED_WITH_NEW_VERSION")]
if busy or (mine and mine[0]["attributes"]["appStoreState"] not in EDITABLE):
    sys.exit("Another version is under way, or this one is already submitted")

if mine:
    ver = mine[0]
else:
    ver = call("POST", "/v1/appStoreVersions", json=body("appStoreVersions",
               {"platform": "IOS", "versionString": VERSION, "releaseType": "AFTER_APPROVAL"}, app=("apps", APP_ID)))["data"]
    print("version", VERSION, "created")
for loc in call("GET", f"/v1/appStoreVersions/{ver['id']}/appStoreVersionLocalizations")["data"]:
    call("PATCH", f"/v1/appStoreVersionLocalizations/{loc['id']}", json=body("appStoreVersionLocalizations", {"whatsNew": notes}, id=loc["id"]))
    print("What's New set for", loc["attributes"]["locale"])
call("PATCH", f"/v1/appStoreVersions/{ver['id']}", json=body("appStoreVersions", {"releaseType": "AFTER_APPROVAL"}, id=ver["id"],
     build=("builds", builds[0]["id"])))
print("build", BUILD, "chosen")

open_ones = call("GET", f"/v1/reviewSubmissions?filter[app]={APP_ID}&filter[platform]=IOS&filter[state]=READY_FOR_REVIEW")["data"]
sub = open_ones[0] if open_ones else call("POST", "/v1/reviewSubmissions", json=body("reviewSubmissions", {"platform": "IOS"}, app=("apps", APP_ID)))["data"]
items = call("GET", f"/v1/reviewSubmissions/{sub['id']}/items")["data"]
if not items:
    call("POST", "/v1/reviewSubmissionItems", json=body("reviewSubmissionItems", reviewSubmission=("reviewSubmissions", sub["id"]),
         appStoreVersion=("appStoreVersions", ver["id"])))
done = call("PATCH", f"/v1/reviewSubmissions/{sub['id']}", json=body("reviewSubmissions", {"submitted": True}, id=sub["id"]))["data"]
print("review submission:", done["attributes"]["state"])
print("version now:", call("GET", f"/v1/appStoreVersions/{ver['id']}")["data"]["attributes"]["appStoreState"])
