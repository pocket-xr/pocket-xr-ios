"""Replace the App Store screenshots of the version being prepared with the PNGs in store/appstore/screenshots.

Files are named iphone-N.png (6.9-inch, 1320 x 2868) and ipad-N.png (13-inch, 2064 x 2752), in order.
Uses the App Store Connect API key in the repo's secrets. Prints only status lines, never a secret.
"""
import glob, hashlib, os, sys, time
import jwt, requests

APP_ID = "6837884413"
API = "https://api.appstoreconnect.apple.com"
KINDS = {"iphone": "APP_IPHONE_67", "ipad": "APP_IPAD_PRO_3GEN_129"}
HERE = os.path.dirname(os.path.abspath(__file__))


def token():
    kid = os.environ["ASC_KEY_ID"].strip()
    iss = os.environ["ASC_ISSUER_ID"].strip()
    p8 = os.environ["ASC_KEY_P8"].replace("\r", "").strip() + "\n"
    now = int(time.time())
    return jwt.encode({"iss": iss, "iat": now, "exp": now + 1100, "aud": "appstoreconnect-v1"}, p8,
                      algorithm="ES256", headers={"kid": kid, "typ": "JWT"})


S = requests.Session()
S.headers["Authorization"] = "Bearer " + token()


def call(method, path, **kw):
    r = S.request(method, API + path, timeout=60, **kw)
    if not r.ok:
        print(method, path, r.status_code, r.text[:800])
        sys.exit(1)
    return r.json() if r.content else {}


versions = call("GET", f"/v1/apps/{APP_ID}/appStoreVersions?filter[platform]=IOS&limit=10")["data"]
editable = [v for v in versions if v["attributes"].get("appStoreState") in ("PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED", "REJECTED", "METADATA_REJECTED")]
if not editable:
    print("No version in Prepare for Submission:", [(v["attributes"]["versionString"], v["attributes"]["appStoreState"]) for v in versions])
    sys.exit(1)
ver = editable[0]
print("version", ver["attributes"]["versionString"], ver["attributes"]["appStoreState"])
locs = call("GET", f"/v1/appStoreVersions/{ver['id']}/appStoreVersionLocalizations")["data"]
for loc in locs:
    print("localization", loc["attributes"]["locale"])
    sets = {s["attributes"]["screenshotDisplayType"]: s for s in
            call("GET", f"/v1/appStoreVersionLocalizations/{loc['id']}/appScreenshotSets?limit=50")["data"]}
    for kind, display in KINDS.items():
        files = sorted(glob.glob(os.path.join(HERE, "screenshots", f"{kind}-*.png")))
        if not files:
            continue
        s = sets.get(display)
        if s is None:
            s = call("POST", "/v1/appScreenshotSets", json={"data": {"type": "appScreenshotSets",
                     "attributes": {"screenshotDisplayType": display},
                     "relationships": {"appStoreVersionLocalization": {"data": {"type": "appStoreVersionLocalizations", "id": loc["id"]}}}}})["data"]
        for old in call("GET", f"/v1/appScreenshotSets/{s['id']}/appScreenshots?limit=50")["data"]:
            call("DELETE", f"/v1/appScreenshots/{old['id']}")
        ids = []
        for f in files:
            data = open(f, "rb").read()
            shot = call("POST", "/v1/appScreenshots", json={"data": {"type": "appScreenshots",
                        "attributes": {"fileName": os.path.basename(f), "fileSize": len(data)},
                        "relationships": {"appScreenshotSet": {"data": {"type": "appScreenshotSets", "id": s["id"]}}}}})["data"]
            for op in shot["attributes"]["uploadOperations"]:
                part = data[op["offset"]:op["offset"] + op["length"]]
                r = requests.request(op["method"], op["url"], data=part,
                                     headers={h["name"]: h["value"] for h in op.get("requestHeaders", [])}, timeout=120)
                r.raise_for_status()
            call("PATCH", f"/v1/appScreenshots/{shot['id']}", json={"data": {"type": "appScreenshots", "id": shot["id"],
                 "attributes": {"uploaded": True, "sourceFileChecksum": hashlib.md5(data).hexdigest()}}})
            ids.append(shot["id"])
            print(" ", display, os.path.basename(f), "uploaded")
        # Wait for Apple to process them and report the result.
        for _ in range(30):
            states = [call("GET", f"/v1/appScreenshots/{i}")["data"]["attributes"].get("assetDeliveryState", {}).get("state") for i in ids]
            if all(st in ("COMPLETE", "FAILED") for st in states):
                break
            time.sleep(5)
        print(" ", display, "states:", states)
        if "FAILED" in states:
            sys.exit(1)
print("done")
