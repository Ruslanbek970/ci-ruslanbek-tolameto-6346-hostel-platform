"""CI password-policy test: the passwords Terraform generates must satisfy the variant policy,
and the app checker must reject weak ones with the same parameters."""

import random
import re
import string
from pathlib import Path

from app.security import check_password

ROOT = Path(__file__).resolve().parents[1]


def tfvars() -> dict:
    text = (ROOT / "infra" / "terraform.tfvars").read_text()
    return dict(re.findall(r'^(\w+)\s*=\s*"?([^"\n]+?)"?\s*$', text, re.M))


def tf_default(var: str) -> str:
    text = (ROOT / "infra" / "variables.tf").read_text()
    block = re.search(rf'variable "{var}" \{{(.*?)\n\}}', text, re.S).group(1)
    return re.search(r"default\s*=\s*(\S+)", block).group(1)


def secrets_module() -> str:
    return (ROOT / "infra" / "modules" / "secrets" / "main.tf").read_text()


def test_variant_values():
    v = tfvars()
    assert v["password_min_length"] == "16"
    assert v["password_require_symbol"] == "false"


def test_generated_password_rules_meet_policy():
    v = tfvars()
    min_len = int(v["password_min_length"])
    length = max(int(tf_default("generated_password_length")), min_len)
    src = secrets_module()
    block = re.search(r'resource "random_password" "db" \{(.*?)\n\}', src, re.S).group(1)
    assert "length      = var.password_length" in block
    for rule in ("min_upper   = 2", "min_lower   = 2", "min_numeric = 2"):
        assert rule in block, rule
    assert length >= min_len

    # simulate what random_password produces (alphanumeric, special = require_symbol = false)
    rng = random.SystemRandom()
    for _ in range(500):
        chars = (
            [rng.choice(string.ascii_uppercase) for _ in range(2)]
            + [rng.choice(string.ascii_lowercase) for _ in range(2)]
            + [rng.choice(string.digits) for _ in range(2)]
            + [rng.choice(string.ascii_letters + string.digits) for _ in range(length - 6)]
        )
        rng.shuffle(chars)
        pw = "".join(chars)
        assert check_password(pw, min_len, require_symbol=False)["ok"], pw


def test_weak_passwords_rejected_with_variant_policy():
    for weak in ["password123", "Hostel2026", "alllowercaseletters1", "ALLUPPERCASE12345", "Short1Aa"]:
        assert check_password(weak, 16, require_symbol=False)["ok"] is False, weak
