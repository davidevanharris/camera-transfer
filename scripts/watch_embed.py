#!/usr/bin/env python3
"""Switch the Apple Watch app in or out of the iPhone app (embedded, built and signed with it).

    python3 scripts/watch_embed.py status | on | off [path/to/project.pbxproj]

The watch target (CameraTransferWatch) always exists in the project and builds on its own
(scheme CameraTransferWatch, watchOS SDK). What this switches is the link from the iPhone app to it:
a target dependency and an "Embed Watch Content" copy phase. With the link off (the committed state)
the iPhone app, its tests and the TestFlight upload do not need the watchOS SDK or a watch App ID and
profile. fastlane switches it on (CT_WATCH=1) just before archiving once signing for the watch exists.

Plain text edits on exact lines, in a file Xcode wrote the same way: nothing else is touched, and
`off` after `on` restores the file byte for byte. Standard library only.
"""
import sys
from pathlib import Path

def oid(n):
    return "AA%022X" % n

APP = "AA0000000000000000000009"        # CameraTransfer (iPhone app) target
WATCH = oid(0x53)                       # CameraTransferWatch target
WATCH_PRODUCT = oid(0x50)
BUILD_FILE, COPY_PHASE, DEPENDENCY, PROXY = oid(0x5A), oid(0x5B), oid(0x5C), oid(0x5D)
PROJECT = "AA0000000000000000000001"

# (section end marker, text inserted before it)
BLOCKS = [
    ("/* End PBXBuildFile section */",
     f"\t\t{BUILD_FILE} /* CameraTransferWatch.app in Embed Watch Content */ = {{isa = PBXBuildFile; "
     f"fileRef = {WATCH_PRODUCT} /* CameraTransferWatch.app */; settings = {{ATTRIBUTES = (RemoveHeadersOnCopy, ); }}; }};\n"),
    ("/* End PBXContainerItemProxy section */",
     f"\t\t{PROXY} /* PBXContainerItemProxy */ = {{\n\t\t\tisa = PBXContainerItemProxy;\n"
     f"\t\t\tcontainerPortal = {PROJECT} /* Project object */;\n\t\t\tproxyType = 1;\n"
     f"\t\t\tremoteGlobalIDString = {WATCH};\n\t\t\tremoteInfo = CameraTransferWatch;\n\t\t}};\n"),
    ("/* End PBXCopyFilesBuildPhase section */",
     f"\t\t{COPY_PHASE} /* Embed Watch Content */ = {{\n\t\t\tisa = PBXCopyFilesBuildPhase;\n"
     f"\t\t\tbuildActionMask = 2147483647;\n\t\t\tdstPath = \"$(CONTENTS_FOLDER_PATH)/Watch\";\n"
     f"\t\t\tdstSubfolderSpec = 16;\n\t\t\tfiles = (\n"
     f"\t\t\t\t{BUILD_FILE} /* CameraTransferWatch.app in Embed Watch Content */,\n\t\t\t);\n"
     f"\t\t\tname = \"Embed Watch Content\";\n\t\t\trunOnlyForDeploymentPostprocessing = 0;\n\t\t}};\n"),
    ("/* End PBXTargetDependency section */",
     f"\t\t{DEPENDENCY} /* PBXTargetDependency */ = {{\n\t\t\tisa = PBXTargetDependency;\n"
     f"\t\t\ttarget = {WATCH} /* CameraTransferWatch */;\n\t\t\ttargetProxy = {PROXY} /* PBXContainerItemProxy */;\n\t\t}};\n"),
]

# Lines added inside the iPhone app target: (line after which to add, the line). Tab-exact.
PHASE_LINE = f"\t\t\t\t{COPY_PHASE} /* Embed Watch Content */,\n"
DEP_LINE = f"\t\t\t\t{DEPENDENCY} /* PBXTargetDependency */,\n"
AFTER_PHASE = "\t\t\t\tAA0000000000000000000027 /* Embed Foundation Extensions */,\n"
AFTER_DEP = "\t\t\t\tAA0000000000000000000025 /* PBXTargetDependency */,\n"


def app_target_span(text):
    start = text.index(f"\t\t{APP} /* CameraTransfer */ = {{\n\t\t\tisa = PBXNativeTarget;")
    end = text.index("\t\t};\n", start) + len("\t\t};\n")
    return start, end


def is_on(text):
    return COPY_PHASE in text


def turn_on(text):
    if is_on(text):
        return text
    for marker, block in BLOCKS:
        assert text.count(marker) == 1, marker
        text = text.replace(marker, block + marker)
    start, end = app_target_span(text)
    target = text[start:end]
    assert target.count(AFTER_PHASE) == 1 and target.count(AFTER_DEP) == 1, "iPhone app target not as expected"
    target = target.replace(AFTER_PHASE, AFTER_PHASE + PHASE_LINE).replace(AFTER_DEP, AFTER_DEP + DEP_LINE)
    return text[:start] + target + text[end:]


def turn_off(text):
    if not is_on(text):
        return text
    start, end = app_target_span(text)
    target = text[start:end]
    assert PHASE_LINE in target and DEP_LINE in target, "iPhone app target not as expected"
    text = text[:start] + target.replace(PHASE_LINE, "").replace(DEP_LINE, "") + text[end:]
    for marker, block in BLOCKS:
        assert block in text, marker
        text = text.replace(block, "")
    return text


def main(argv):
    if len(argv) < 2 or argv[1] not in ("status", "on", "off"):
        print(__doc__)
        return 2
    default = Path(__file__).resolve().parent.parent / "CameraTransfer.xcodeproj" / "project.pbxproj"
    path = Path(argv[2]) if len(argv) > 2 else default
    text = path.read_text()
    if argv[1] == "status":
        print("on" if is_on(text) else "off")
        return 0
    new = turn_on(text) if argv[1] == "on" else turn_off(text)
    if new != text:
        path.write_text(new)
    print(f"watch app is {'embedded in' if argv[1] == 'on' else 'left out of'} the iPhone app ({path.name})")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
