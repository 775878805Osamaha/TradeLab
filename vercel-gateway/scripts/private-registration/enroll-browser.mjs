// Private operator UI adapter only. No HTTP endpoint or ambient account selection.
// Each step requires a distinct user gesture. The server remains authoritative.
const rp = 'tradelab-ctrader-preview-ro.vercel.app';
const opaque = x => typeof x === 'string' && /^[A-Za-z0-9_-]{43}$/.test(x);
const requireValid = ok => { if (!ok) throw Error('enrollment_unavailable'); };
export function enrollmentUI(port) {
  let state = 'initial', pending, id;
  function guard() {
    requireValid(window.top === window && isSecureContext && location.origin === 'https://' + rp &&
      document.visibilityState === 'visible' && navigator.userActivation.isActive &&
      typeof PublicKeyCredential.parseCreationOptionsFromJSON === 'function' &&
      typeof PublicKeyCredential.parseRequestOptionsFromJSON === 'function' &&
      typeof PublicKeyCredential.prototype.toJSON === 'function');
  }
  function check(step) {
    requireValid(opaque(step?.handle) && opaque(step.options?.challenge) &&
      step.options.timeout > 0 && step.options.timeout <= 120000);
  }
  return Object.freeze({
    async create() {
      requireValid(state === 'initial');
      state = 'busy';
      try {
        guard();
        const start = await port.begin();
        check(start);
        const o = start.options;
        requireValid(o.rp?.id === rp && o.user?.name === 'tradelab-owner' && opaque(o.user.id) &&
          o.authenticatorSelection?.userVerification === 'required' &&
          o.authenticatorSelection.residentKey === 'required' && o.attestation === 'none' &&
          !o.extensions?.appidExclude);
        guard();
        const credential = await navigator.credentials.create({
          publicKey: PublicKeyCredential.parseCreationOptionsFromJSON(o)
        });
        id = credential.id;
        const next = await port.register({handle:start.handle,response:credential.toJSON()});
        check(next);
        const p = next.options;
        requireValid(next.handle !== start.handle && p.challenge !== o.challenge && p.rpId === rp &&
          p.userVerification === 'required' && p.allowCredentials?.length === 1 &&
          p.allowCredentials[0].id === id && !p.extensions?.appid);
        pending = {handle:next.handle,publicKey:PublicKeyCredential.parseRequestOptionsFromJSON(p)};
        state = 'proof';
        return 'proof_required';
      } catch { state = 'closed'; return 'stopped'; }
    },
    async prove() {
      requireValid(state === 'proof');
      state = 'closed';
      const current = pending;
      pending = undefined;
      try {
        guard();
        const credential = await navigator.credentials.get({publicKey:current.publicKey});
        requireValid(credential.id === id);
        return await port.prove({handle:current.handle,response:credential.toJSON()}) === true
          ? 'verified' : 'unconfirmed';
      } catch { return 'unconfirmed'; }
    }
  });
}
