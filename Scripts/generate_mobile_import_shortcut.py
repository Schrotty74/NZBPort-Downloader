import argparse
import plistlib
import subprocess
import tempfile
import uuid
from pathlib import Path


def uid():
    return str(uuid.uuid4()).upper()


def token_text(*parts):
    text = ""
    attachments = {}
    for part in parts:
        if isinstance(part, str):
            text += part
        else:
            offset = len(text.encode("utf-16-le")) // 2
            attachments[f"{{{offset}, 1}}"] = part
            text += "￼"
    value = {"string": text}
    if attachments:
        value["attachmentsByRange"] = attachments
    return {"WFSerializationType": "WFTextTokenString", "Value": value}


def attachment(value):
    return {"WFSerializationType": "WFTextTokenAttachment", "Value": value}


def output(action_id, name):
    return {"OutputUUID": action_id, "Type": "ActionOutput", "OutputName": name}


def fields(values):
    items = [
        {"WFItemType": 0, "WFKey": token_text(key), "WFValue": value}
        for key, value in values.items()
    ]
    return {"WFSerializationType": "WFDictionaryFieldValue", "Value": {"WFDictionaryFieldValueItems": items}}


actions = []


def add(identifier, parameters):
    action_id = uid()
    actions.append({
        "WFWorkflowActionIdentifier": f"is.workflow.actions.{identifier}",
        "WFWorkflowActionParameters": {**parameters, "UUID": action_id},
    })
    return action_id


# The import questions set these fields once in the user's own copy.
server_id = add("gettext", {"WFTextActionText": "", "CustomOutputName": "Mac address"})
code_id = add("gettext", {"WFTextActionText": "", "CustomOutputName": "Access code"})
server = output(server_id, "Mac address")
code = output(code_id, "Access code")
shared = {"Type": "ExtensionInput"}


def send_request(url, content_type, body_type, **body):
    response_id = add("downloadurl", {
        "WFURL": url,
        "WFHTTPMethod": "POST",
        "WFHTTPBodyType": body_type,
        "ShowHeaders": True,
        "WFHTTPHeaders": fields({
            "Authorization": token_text("Bearer ", code),
            "Content-Type": token_text(content_type),
        }),
        **body,
    })
    message_id = add("getvalueforkey", {
        "WFInput": attachment(output(response_id, "Contents of URL")),
        "WFDictionaryKey": "message",
        "WFGetDictionaryValueType": "Value",
    })
    add("showresult", {"Text": token_text(output(message_id, "Dictionary Value"))})


def send_link(link):
    send_request(token_text(server, "/api/jobs"), "application/json", "JSON",
                 WFJSONValues=fields({"link": token_text(link)}))


def marker(kind, group, mode, **fields):
    add(kind, {"GroupingIdentifier": group, "WFControlFlowMode": mode, **fields})


condition = uid()
marker("conditional", condition, 0,
       WFInput={"Type": "Variable", "Variable": attachment(shared)},
       WFCondition=100)
menu = uid()
marker("choosefrommenu", menu, 0, WFMenuPrompt="What did you share?",
       WFMenuItems=["NZBlnk", "NZB file"])

marker("choosefrommenu", menu, 1, WFMenuItemTitle="NZBlnk")
send_link(shared)

marker("choosefrommenu", menu, 1, WFMenuItemTitle="NZB file")
name = add("properties.files", {"WFContentItemPropertyName": "Name", "WFInput": attachment(shared)})
encoded = add("urlencode", {"WFEncodeMode": "Encode", "WFInput": attachment(output(name, "Details of Files"))})
send_request(token_text(server, "/api/jobs?filename=", output(encoded, "URL Encoded Text")),
             "application/octet-stream", "File", WFRequestVariable=attachment(shared), WFFormValues=fields({}))

marker("choosefrommenu", menu, 2)
marker("conditional", condition, 1)
clipboard = add("getclipboard", {})
send_link(output(clipboard, "Clipboard"))
marker("conditional", condition, 2)

workflow = {
    "WFWorkflowName": "NZBPort Downloader Import 2",
    "WFWorkflowClientVersion": "5037.0.17",
    "WFWorkflowMinimumClientVersion": 900,
    "WFWorkflowMinimumClientVersionString": "900",
    "WFWorkflowIcon": {"WFWorkflowIconStartColor": 463140863, "WFWorkflowIconGlyphNumber": 59511},
    "WFWorkflowTypes": ["ActionExtension"],
    "WFQuickActionSurfaces": [],
    "WFWorkflowInputContentItemClasses": ["WFURLContentItem", "WFStringContentItem", "WFFileContentItem", "WFGenericFileContentItem"],
    "WFWorkflowOutputContentItemClasses": [],
    "WFWorkflowImportQuestions": [
        {
            "ActionIndex": 0,
            "Category": "Parameter",
            "ParameterKey": "WFTextActionText",
            "Text": "Mac address without a trailing slash / Mac-Adresse ohne abschließenden Schrägstrich",
            "DefaultValue": "",
        },
        {
            "ActionIndex": 1,
            "Category": "Parameter",
            "ParameterKey": "WFTextActionText",
            "Text": "Access code / Zugangscode",
            "DefaultValue": "",
        },
    ],
    "WFWorkflowHasShortcutInputVariables": True,
    "WFWorkflowHasOutputFallback": False,
    "WFWorkflowActions": actions,
}
arguments = argparse.ArgumentParser(description="Generate the portable NZBPort Downloader shortcut.")
arguments.add_argument("--unsigned-output", type=Path, help="Write just the workflow plist for inspection.")
args = arguments.parse_args()
resource = Path(__file__).resolve().parents[1] / "Sources/DownloaderCore/Resources/MobileImport.shortcut"
if args.unsigned_output:
    args.unsigned_output.write_bytes(plistlib.dumps(workflow, fmt=plistlib.FMT_BINARY, sort_keys=False))
else:
    with tempfile.TemporaryDirectory(prefix="nzbport-shortcut-", dir=resource.parent) as temp_dir:
        unsigned = Path(temp_dir) / "MobileImport.wflow"
        signed = Path(temp_dir) / "MobileImport.shortcut"
        unsigned.write_bytes(plistlib.dumps(workflow, fmt=plistlib.FMT_BINARY, sort_keys=False))
        subprocess.run(["shortcuts", "sign", "--mode", "anyone", "--input", str(unsigned), "--output", str(signed)],
                       check=True)
        with signed.open("rb") as handle:
            if handle.read(4) != b"AEA1":
                raise ValueError("Apple Shortcuts did not produce a signed container.")
        signed.replace(resource)
    print(resource)
