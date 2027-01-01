// RoamForge browser WebAssembly slicer bridge (connects Flutter Web to engine-st.wasm).
// Expects the AGPL-3.0 slicer runtime (manifest.json, host.*.js, engine-st.mjs, engine-st.wasm)
// to be served at ./engine/ alongside the web app.

(function () {
  var _state = {
    worker: null,
    manifest: null,
    ready: false,
    nextId: 1,
    pending: new Map(),
  };

  function _resetWorker(err) {
    _state.ready = false;
    _state.worker = null;
    _state.pending.forEach(function (entry) {
      entry.reject(err || new Error('Wasm slicer worker reset'));
    });
    _state.pending.clear();
  }

  async function ensureWorker(baseUrl) {
    if (_state.worker && _state.ready) return _state.worker;
    var root = new URL(baseUrl || './engine/', window.location.href);
    var mResp = await fetch(new URL('manifest.json', root));
    if (!mResp.ok) {
      throw new Error('Wasm slicer runtime not found at ' + root.href);
    }
    var manifest = await mResp.json();
    _state.manifest = manifest;
    var hostFile = manifest.host && manifest.host.file;
    if (!hostFile) {
      throw new Error('Invalid slicer manifest: missing host.file');
    }

    var worker = new Worker(new URL(hostFile, root), { type: 'module' });
    _state.worker = worker;

    worker.onmessage = function (ev) {
      var msg = ev.data || {};
      if (msg.id && _state.pending.has(msg.id)) {
        var entry = _state.pending.get(msg.id);
        if (msg.type === 'progress' && entry.onProgress) {
          entry.onProgress(msg);
          return;
        }
        _state.pending.delete(msg.id);
        if (msg.ok === false || msg.error) {
          entry.reject(new Error((msg.error && msg.error.message) || String(msg.error || 'Slicing failed')));
        } else {
          entry.resolve(msg.result || msg);
        }
      }
    };
    worker.onerror = function (ev) {
      _resetWorker(new Error(ev.message || 'Wasm slicer worker error'));
    };

    _state.ready = true;
    return worker;
  }

  async function isAvailable(baseUrl) {
    try {
      var root = new URL(baseUrl || './engine/', window.location.href);
      var resp = await fetch(new URL('manifest.json', root), { method: 'HEAD' });
      return resp.ok;
    } catch (_) {
      return false;
    }
  }

  async function sliceStl(reqJson, stlBytes, onProgress) {
    var req = typeof reqJson === 'string' ? JSON.parse(reqJson) : reqJson;
    var worker = await ensureWorker(req.baseUrl);
    var id = _state.nextId++;
    var copy = stlBytes instanceof Uint8Array ? stlBytes : new Uint8Array(stlBytes);

    return new Promise(function (resolve, reject) {
      _state.pending.set(id, { resolve: resolve, reject: reject, onProgress: onProgress });
      worker.postMessage(
        {
          id: id,
          op: 'slice',
          params: {
            configs: {
              machine: req.machine,
              process: req.process,
              filaments: [req.filament],
            },
            objects: [
              {
                name: req.filename || 'model.stl',
                stlBytes: copy,
              },
            ],
          },
        },
        [copy.buffer]
      );
    });
  }

  window.RoamForgeWasmSlicer = {
    isAvailable: isAvailable,
    sliceStl: sliceStl,
  };
})();
