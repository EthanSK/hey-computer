"""Bounded recovery for Apple signing services. Never repeat a notarization upload."""

import json
import re
import subprocess
import sys
import time
import uuid


def invoke(command, transient=None, *, retry_delays=()):
    for delay in (*retry_delays, None):
        result = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        if result.returncode == 0:
            if result.stderr:
                print(result.stderr, file=sys.stderr, end="")
            return result.stdout
        if delay is None or not transient or not transient(result.stderr):
            raise SystemExit(result.stderr.strip() or f"{command[0]} failed ({result.returncode})")
        if delay:
            print(f"Notarization status unavailable. Checking again in {delay} seconds.", file=sys.stderr)
            time.sleep(delay)
        else:
            print("Code signing timestamp unavailable. Retrying this step once.", file=sys.stderr)


def sign(args):
    # Only re-sign the same staged component and still require a trusted timestamp.
    def timestamp_unavailable(message):
        return "--timestamp" in args and "--force" in args and message.strip().endswith(
            ": The timestamp service is not available.")
    invoke(["codesign", *args], timestamp_unavailable, retry_delays=(0,))


def notarize(archive, auth):
    # The runner can go offline after Apple has the archive. Poll that same UUID
    # instead of submitting another copy or accepting an unverified status.
    tool = ["xcrun", "notarytool"]
    options = [*auth, "--output-format", "json"]
    upload = json.loads(invoke([*tool, "submit", archive, *options]))
    identifier = str(uuid.UUID(upload["id"]))
    print(f"Checking notarization {identifier}", file=sys.stderr)

    def disconnected(message):
        return re.search(r"\bNSURLErrorDomain Code=-(?:1009|1005|1001)\b", message)

    # An immediate retry failed on the same outage as the first status read.
    # Only the read for this submission may wait for the network to recover.
    result = json.loads(invoke([*tool, "wait", identifier, *options], disconnected,
                               retry_delays=(5, 15, 30, 60, 120)))
    if str(uuid.UUID(result["id"])) != identifier or result["status"] != "Accepted":
        raise SystemExit(f"Notarization {identifier} was not accepted or did not match")
    return result


if __name__ == "__main__":
    if sys.argv[1] == "sign":
        sign(sys.argv[2:])
    elif sys.argv[1] == "notarize":
        print(json.dumps(notarize(sys.argv[2], sys.argv[3:])))
    else:
        raise SystemExit("Expected sign or notarize")
