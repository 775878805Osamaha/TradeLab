"""Owner-local app provider policy projection; never configures or calls a model."""

from research_model_adapters import _ENDPOINTS, configured_provider_status


def provider_status():
    """Expose capabilities without reading owner credentials or contacting hosts."""
    return {
        "schema": "tradelab.quant.provider-policy.v1",
        "providers": {
            kind: configured_provider_status(
                kind, "inspection-only", authorized_remote=False, env={}
            )
            for kind in sorted(_ENDPOINTS)
        },
        "inference_allowed": False,
        "credential_inputs_allowed": False,
        "request_token_limit": 0,
    }
