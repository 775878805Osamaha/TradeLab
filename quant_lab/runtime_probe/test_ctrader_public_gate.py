import json
from unittest import TestCase

from runtime_probe.test_preview_ctrader_android import host, ORIGIN, SIGN


class ReadOnlyPublicGate(TestCase):
    def setUp(self):
        self.readiness = {"protocol":"tradelab.preview34.ctrader.v1","scope":"accounts",
                          "enabled":True,"readOnly":True}
        self.association = [{"relation":["delegate_permission/common.handle_all_urls"],
                             "target":{"namespace":"android_app","package_name":host.PACKAGE,
                                       "sha256_cert_fingerprints":[SIGN]}}]
        self.paths = []

    def fetch(self,url):
        self.paths.append(url)
        if url.endswith("/assetlinks.json"):
            return json.dumps(self.association).encode()
        return json.dumps(self.readiness).encode()

    def test_exact_public_handoff_checks_only_two_gets(self):
        output = host.verify_public_gate(ORIGIN,SIGN,fetch=self.fetch)
        self.assertTrue(output["verified_public_gate"])
        self.assertFalse(output["owner_authorization_attempted"])
        self.assertEqual(self.paths,[ORIGIN+"/.well-known/assetlinks.json",
                                    ORIGIN+"/auth/ctrader/preview34/readiness"])

    def test_staging_association_can_be_verified_without_claiming_oauth_readiness(self):
        stage = "https://tradelab-ctrader-preview-ro.vercel.app"
        association = host.verify_app_links(stage, SIGN, fetch=self.fetch)
        self.assertTrue(association["verified_public_association"])
        self.assertFalse(association["provider_readiness_checked"])
        self.assertFalse(association["owner_authorization_attempted"])
        self.assertEqual(self.paths, [stage+"/.well-known/assetlinks.json"])
        self.association[0]["target"]["package_name"] = "com.tradelab.integratedpreview"
        with self.assertRaisesRegex(ValueError,"Android domain"):
            host.verify_app_links(stage, SIGN, fetch=self.fetch)
        with self.assertRaisesRegex(ValueError,"staging"):
            host.verify_public_gate(stage,SIGN,fetch=self.fetch)

    def test_staging_broader_scope_or_wrong_signer_cannot_open_consent(self):
        with self.assertRaisesRegex(ValueError,"staging"):
            host.verify_public_gate("https://tradelab-ctrader-preview-ro.vercel.app",SIGN,fetch=self.fetch)
        self.assertEqual(self.paths,[])
        self.readiness["scope"] = "trading"
        with self.assertRaisesRegex(ValueError,"read-only"):
            host.verify_public_gate(ORIGIN,SIGN,fetch=self.fetch)
        self.association[0]["target"]["sha256_cert_fingerprints"] = ["AA:"*31+"AA"]
        with self.assertRaisesRegex(ValueError,"Android domain"):
            host.verify_public_gate(ORIGIN,SIGN,fetch=self.fetch)

    def test_exact_registered_vercel_still_needs_signed_association_and_live_readonly(self):
        stage = "https://tradelab-ctrader-preview-ro.vercel.app"
        callback = stage + host.CALLBACK_PATH
        for app_id, returned, origin in [
                ("46500", callback, stage),
                ("46509", callback + "/", stage),
                ("46509", callback, "https://other.vercel.app")]:
            with self.assertRaisesRegex(ValueError,"staging"):
                host.verify_public_gate(origin, SIGN, fetch=self.fetch,
                                        registered_application_id=app_id, registered_callback=returned)
        self.assertEqual(self.paths, [])
        options = {"fetch":self.fetch, "registered_application_id":"46509", "registered_callback":callback}
        self.readiness["enabled"] = False
        with self.assertRaisesRegex(ValueError,"not live"):
            host.verify_public_gate(stage, SIGN, **options)
        self.readiness["enabled"] = True
        self.assertTrue(host.verify_public_gate(stage, SIGN, **options)["verified_public_gate"])

    def test_duplicate_boolean_metadata_is_rejected(self):
        def fetch(url):
            if url.endswith("/assetlinks.json"):
                return self.fetch(url)
            return b'{"enabled":false,"enabled":true,"scope":"accounts","readOnly":true}'
        with self.assertRaisesRegex(ValueError,"ambiguous"):
            host.verify_public_gate(ORIGIN,SIGN,fetch=fetch)
