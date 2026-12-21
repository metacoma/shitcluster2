#!/usr/bin/env python3
"""Idempotent GitOps reconciler for Open WebUI workspace state.

Reads declarative desired state from /config (mounted ConfigMap) and applies it
through the Open WebUI admin API. Run as a short-lived Kubernetes Job after
Open WebUI is ready. No secrets are stored in the ConfigMap; the admin password
comes from the existing openwebui-secrets Kubernetes Secret.
"""

from __future__ import annotations

import json
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from typing import Any


BASE_URL = os.environ["OPENWEBUI_URL"].rstrip("/")
ADMIN_EMAIL = os.environ.get("OPENWEBUI_ADMIN_EMAIL", "")
ADMIN_PASSWORD = os.environ["OPENWEBUI_ADMIN_PASSWORD"]
CONFIG_DIR = os.environ.get("BOOTSTRAP_CONFIG_DIR", "/config")
PROMPT_COMMAND = "chatgpt-like"
PROMPT_NAME = "ChatGPT-like"


def log(message: str) -> None:
    print(message, flush=True)


def quote(value: str) -> str:
    return urllib.parse.quote(value, safe="")


def request(
    method: str,
    path: str,
    payload: dict[str, Any] | None = None,
    token: str | None = None,
    timeout: int = 30,
) -> tuple[int, Any]:
    headers = {"Accept": "application/json"}
    data = None
    if payload is not None:
        data = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        headers["Content-Type"] = "application/json"
    if token:
        headers["Authorization"] = f"Bearer {token}"

    req = urllib.request.Request(
        BASE_URL + path, data=data, headers=headers, method=method
    )
    try:
        with urllib.request.urlopen(req, timeout=timeout) as response:
            status = response.status
            raw = response.read().decode("utf-8", errors="replace")
    except urllib.error.HTTPError as error:
        status = error.code
        raw = error.read().decode("utf-8", errors="replace")
    except Exception:
        raise

    if not raw:
        return status, None
    try:
        return status, json.loads(raw)
    except json.JSONDecodeError:
        return status, raw[:1000]


def expect_ok(
    status: int, body: Any, operation: str, allow_status: tuple[int, ...] = (200,)
) -> None:
    if status not in allow_status:
        snippet = str(body)[:500]
        raise RuntimeError(f"{operation} failed: HTTP {status}: {snippet}")


def load_json(name: str) -> Any:
    with open(os.path.join(CONFIG_DIR, name), "r", encoding="utf-8") as handle:
        return json.load(handle)


def load_text(name: str) -> str:
    with open(os.path.join(CONFIG_DIR, name), "r", encoding="utf-8") as handle:
        return handle.read()


def wait_for_api() -> None:
    deadline = time.time() + 900
    last_error = "not attempted"
    while time.time() < deadline:
        try:
            health_status, _ = request("GET", "/health", timeout=10)
            if health_status == 200:
                ready_status, _ = request("GET", "/ready", timeout=10)
                if ready_status == 200:
                    return
                last_error = f"ready HTTP {ready_status}"
            else:
                last_error = f"health HTTP {health_status}"
        except Exception as error:  # connection refused while pod/service starts
            last_error = str(error)[:200]
        time.sleep(3)
    raise RuntimeError(f"Open WebUI API not ready after 15 minutes: {last_error}")


def sign_in() -> str:
    deadline = time.time() + 180
    last_error = ""
    while time.time() < deadline:
        try:
            status, body = request(
                "POST",
                "/api/v1/auths/signin",
                {"email": ADMIN_EMAIL, "password": ADMIN_PASSWORD},
            )
            if status == 200 and isinstance(body, dict) and body.get("token"):
                return body["token"]
            last_error = f"HTTP {status}: {str(body)[:300]}"
        except Exception as error:
            last_error = str(error)[:200]
        time.sleep(3)
    raise RuntimeError(f"Open WebUI admin sign-in failed: {last_error}")


def sync_skills(token: str) -> None:
    skills = load_json("skills.json")
    _status, existing = request("GET", "/api/v1/skills/", token=token)
    existing_ids: set[str] = set()
    if isinstance(existing, list):
        existing_ids = {skill.get("id") for skill in existing if isinstance(skill, dict)}

    for spec in skills:
        skill_id = spec["id"]
        file_name = spec.get("file") or f"{skill_id}.md"
        content = load_text(file_name)
        desired = {
            "id": skill_id,
            "name": spec.get("name") or skill_id,
            "description": spec.get("description") or "",
            "content": content,
            "meta": spec.get("meta") or {},
            "is_active": True,
        }

        if skill_id not in existing_ids:
            status, body = request(
                "POST", "/api/v1/skills/create", desired, token=token
            )
            expect_ok(status, body, f"create skill {skill_id}")
            log(f"skill {skill_id}: created")
            continue

        status, current = request(
            "GET", f"/api/v1/skills/id/{quote(skill_id)}", token=token
        )
        expect_ok(status, current, f"read skill {skill_id}")
        changed = not isinstance(current, dict) or any(
            current.get(key) != desired[key]
            for key in ("name", "description", "content")
        )
        if changed:
            # Omit is_active here so the update does not silently activate the
            # skill; activation is handled explicitly below via /toggle.
            update_payload = {
                key: value for key, value in desired.items() if key != "is_active"
            }
            status, body = request(
                "POST",
                f"/api/v1/skills/id/{quote(skill_id)}/update",
                update_payload,
                token=token,
            )
            expect_ok(status, body, f"update skill {skill_id}")
            log(f"skill {skill_id}: updated")
        else:
            log(f"skill {skill_id}: unchanged")

        if isinstance(current, dict) and current.get("is_active") is False:
            status, body = request(
                "POST",
                f"/api/v1/skills/id/{quote(skill_id)}/toggle",
                token=token,
            )
            expect_ok(status, body, f"activate skill {skill_id}")
            log(f"skill {skill_id}: activated")


def sync_prompt(token: str, content: str) -> None:
    desired_fields = {
        "name": PROMPT_NAME,
        "content": content,
        "data": {},
        "meta": {
            "description": "Migrated from LibreChat prompt group ChatGPT-like"
        },
        "tags": ["librechat-migrated"],
    }
    status, prompts = request("GET", "/api/v1/prompts/", token=token)
    expect_ok(status, prompts, "list prompts")
    if not isinstance(prompts, list):
        raise RuntimeError(f"unexpected prompts response: {str(prompts)[:300]}")

    current = next(
        (
            prompt
            for prompt in prompts
            if isinstance(prompt, dict) and prompt.get("command") == PROMPT_COMMAND
        ),
        None,
    )

    if current is None:
        payload = {"command": PROMPT_COMMAND, "access_grants": [], **desired_fields}
        status, body = request(
            "POST", "/api/v1/prompts/create", payload, token=token
        )
        expect_ok(status, body, "create prompt ChatGPT-like")
        log(f"prompt {PROMPT_COMMAND}: created")
        return

    prompt_id = current["id"]
    changed = any(
        current.get(key) != desired_fields[key]
        for key in ("name", "content", "data", "meta", "tags")
    )
    if changed:
        payload = {"command": PROMPT_COMMAND, **desired_fields}
        status, body = request(
            "POST",
            f"/api/v1/prompts/id/{quote(prompt_id)}/update",
            payload,
            token=token,
        )
        expect_ok(status, body, "update prompt ChatGPT-like")
        log(f"prompt {PROMPT_COMMAND}: updated")
    else:
        log(f"prompt {PROMPT_COMMAND}: unchanged")

    if current.get("is_active") is False:
        status, body = request(
            "POST",
            f"/api/v1/prompts/id/{quote(prompt_id)}/toggle",
            token=token,
        )
        expect_ok(status, body, "activate prompt ChatGPT-like")
        log(f"prompt {PROMPT_COMMAND}: activated")


def normalize_controls(controls: Any) -> Any:
    """Match the Pydantic ModelControl dump (display defaults are omitted)."""
    if not isinstance(controls, dict):
        return controls
    normalized: dict[str, Any] = {}
    for key, control in controls.items():
        if not isinstance(control, dict):
            normalized[key] = control
            continue
        item = dict(control)
        if item.get("display") == "menu":
            item.pop("display", None)
        normalized[key] = item
    return normalized


def normalize_params(params: Any) -> dict[str, Any]:
    result = dict(params or {})
    if "model_controls" in result:
        result["model_controls"] = normalize_controls(result["model_controls"])
    return result


def model_matches(current: dict[str, Any], desired: dict[str, Any]) -> bool:
    if current.get("name") != desired["name"]:
        return False
    if current.get("base_model_id") != desired.get("base_model_id"):
        return False
    if bool(current.get("is_active")) != bool(desired.get("is_active", True)):
        return False
    current_meta = current.get("meta") or {}
    desired_meta = desired.get("meta") or {}
    if sorted(current_meta.get("toolIds") or []) != sorted(
        desired_meta.get("toolIds") or []
    ):
        return False
    return normalize_params(current.get("params")) == normalize_params(
        desired.get("params")
    )


def sync_model(token: str, model: dict[str, Any]) -> None:
    model_id = model["id"]
    status, current = request(
        "GET", f"/api/v1/models/model?id={quote(model_id)}", token=token
    )

    if status != 200 or not isinstance(current, dict) or not current.get("id"):
        if status not in (200, 401, 404):
            expect_ok(status, current, f"read model {model_id}")
        payload = {**model, "access_grants": []}
        status, body = request("POST", "/api/v1/models/create", payload, token=token)
        expect_ok(status, body, f"create model {model_id}")
        log(f"model {model_id}: created")
        return

    if not model_matches(current, model):
        payload = {**model, "access_grants": current.get("access_grants") or []}
        status, body = request(
            "POST", "/api/v1/models/model/update", payload, token=token
        )
        expect_ok(status, body, f"update model {model_id}")
        log(f"model {model_id}: updated")
    else:
        log(f"model {model_id}: unchanged")


def sync_model_visibility(token: str, keep_model_id: str) -> None:
    status, upstream = request("GET", "/openai/models", token=token)
    expect_ok(status, upstream, "list upstream OpenAI models")
    upstream_items = upstream.get("data") if isinstance(upstream, dict) else upstream
    if not isinstance(upstream_items, list):
        raise RuntimeError(
            f"unexpected /openai/models response: {str(upstream)[:300]}"
        )
    upstream_ids = {
        item.get("id")
        for item in upstream_items
        if isinstance(item, dict) and item.get("id")
    }

    status, workspace_models = request("GET", "/api/v1/models/all", token=token)
    expect_ok(status, workspace_models, "list workspace models")
    workspace_ids = {
        item.get("id")
        for item in workspace_models
        if isinstance(item, dict) and item.get("id")
    } if isinstance(workspace_models, list) else set()

    candidates = sorted((upstream_ids | workspace_ids) - {keep_model_id})
    if not upstream_ids:
        raise RuntimeError("upstream model list is empty; refusing to reconcile")

    for model_id in candidates:
        status, current = request(
            "GET", f"/api/v1/models/model?id={quote(model_id)}", token=token
        )
        if status == 200 and isinstance(current, dict) and current.get("id"):
            if current.get("is_active") is False:
                log(f"model {model_id}: already hidden")
                continue
            status, body = request(
                "POST",
                f"/api/v1/models/model/toggle?id={quote(model_id)}",
                token=token,
            )
            expect_ok(status, body, f"hide model {model_id}")
            log(f"model {model_id}: hidden")
            continue

        if status not in (200, 401, 404):
            expect_ok(status, current, f"read model {model_id}")

        payload = {
            "id": model_id,
            "base_model_id": None,
            "name": model_id,
            "meta": {"toolIds": []},
            "params": {},
            "is_active": False,
        }
        status, body = request("POST", "/api/v1/models/create", payload, token=token)
        expect_ok(status, body, f"create inactive override for {model_id}")
        log(f"model {model_id}: hidden via inactive override")


def main() -> int:
    if not ADMIN_EMAIL:
        raise RuntimeError("OPENWEBUI_ADMIN_EMAIL is empty")

    prompt_text = load_text("prompt.txt")
    model = load_json("model.json")
    model.setdefault("params", {})["system"] = prompt_text
    model.setdefault("meta", {})
    model.setdefault("is_active", True)

    wait_for_api()
    token = sign_in()
    log("authenticated as Open WebUI admin")

    sync_skills(token)
    sync_prompt(token, prompt_text)
    sync_model(token, model)
    sync_model_visibility(token, model["id"])

    # Verify the resulting visible model list contains exactly one model and
    # that the configured controls are exposed to the chat UI.
    query = urllib.parse.urlencode({"refresh": "true"})
    status, merged = request("GET", f"/api/models?{query}", token=token)
    expect_ok(status, merged, "verify model list")
    items = merged.get("data") if isinstance(merged, dict) else merged
    if not isinstance(items, list):
        raise RuntimeError(f"unexpected /api/models response: {str(merged)[:300]}")
    visible_ids = [item.get("id") for item in items if isinstance(item, dict)]
    if visible_ids != [model["id"]]:
        raise RuntimeError(
            f"visible models mismatch: expected [{model['id']}], got {visible_ids}"
        )
    visible_info = items[0].get("info") or {}
    controls = (visible_info.get("params") or {}).get("model_controls") or {}
    if "thinking" not in controls:
        raise RuntimeError("model controls were not exposed by /api/models")
    log(f"verified visible model: {visible_ids[0]} (thinking control present)")
    log("reconcile complete")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as error:
        print(f"ERROR: {error}", file=sys.stderr, flush=True)
        sys.exit(1)
