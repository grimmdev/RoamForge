// RoamForge browser WebAssembly slicer bridge (connects Flutter Web to engine-st.wasm).
// Speaks Muon3D protocol v2: opens the worker, sends `load` ({ variant: 'st' }),
// parses binary/ASCII STL into Float32Array `positions` centered on the bed, and sends `slice`.

(function () {
  var _state = {
    worker: null,
    manifest: null,
    loaded: false,
    nextId: 1,
    pending: new Map(),
  };

  function _resetWorker(err) {
    _state.loaded = false;
    _state.worker = null;
    _state.pending.forEach(function (entry) {
      entry.reject(err || new Error('Wasm slicer worker reset'));
    });
    _state.pending.clear();
  }

  function _parseStlPositions(bytes) {
    var u8 = bytes instanceof Uint8Array ? bytes : new Uint8Array(bytes);
    if (u8.byteLength >= 84) {
      var dv = new DataView(u8.buffer, u8.byteOffset, u8.byteLength);
      var triCount = dv.getUint32(80, true);
      if (84 + triCount * 50 === u8.byteLength) {
        var pos = new Float32Array(triCount * 9);
        var p = 0;
        for (var i = 0; i < triCount; i++) {
          var base = 84 + i * 50 + 12;
          for (var k = 0; k < 9; k++) {
            pos[p++] = dv.getFloat32(base + k * 4, true);
          }
        }
        return pos;
      }
    }
    // ASCII STL fallback
    var text = new TextDecoder('utf-8').decode(u8);
    var coords = [];
    var re = /vertex\s+([-+]?\d*\.?\d+(?:[eE][-+]?\d+)?)\s+([-+]?\d*\.?\d+(?:[eE][-+]?\d+)?)\s+([-+]?\d*\.?\d+(?:[eE][-+]?\d+)?)/g;
    var m;
    while ((m = re.exec(text)) !== null) {
      coords.push(parseFloat(m[1]), parseFloat(m[2]), parseFloat(m[3]));
    }
    if (coords.length < 9) {
      throw new Error('STL contains no valid triangles');
    }
    return new Float32Array(coords);
  }

  function _bedCenter(machine) {
    var area = machine && machine.printable_area ? machine.printable_area : ['0x0', '220x0', '220x220', '0x220'];
    var list = Array.isArray(area) ? area : String(area).split(',');
    var minX = Infinity, maxX = -Infinity, minY = Infinity, maxY = -Infinity;
    for (var i = 0; i < list.length; i++) {
      var parts = String(list[i]).trim().split('x');
      if (parts.length !== 2) continue;
      var x = Number(parts[0]), y = Number(parts[1]);
      if (Number.isFinite(x) && Number.isFinite(y)) {
        if (x < minX) minX = x;
        if (x > maxX) maxX = x;
        if (y < minY) minY = y;
        if (y > maxY) maxY = y;
      }
    }
    if (!Number.isFinite(minX)) return [110, 110];
    return [(minX + maxX) * 0.5, (minY + maxY) * 0.5];
  }

  function _placeOnBed(positions, centerXY) {
    var minX = Infinity, maxX = -Infinity;
    var minY = Infinity, maxY = -Infinity;
    var minZ = Infinity;
    for (var i = 0; i < positions.length; i += 3) {
      var x = positions[i], y = positions[i + 1], z = positions[i + 2];
      if (x < minX) minX = x;
      if (x > maxX) maxX = x;
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;
      if (z < minZ) minZ = z;
    }
    var dx = centerXY[0] - (minX + maxX) * 0.5;
    var dy = centerXY[1] - (minY + maxY) * 0.5;
    var dz = -minZ;
    var out = new Float32Array(positions.length);
    for (var j = 0; j < positions.length; j += 3) {
      out[j] = positions[j] + dx;
      out[j + 1] = positions[j + 1] + dy;
      out[j + 2] = positions[j + 2] + dz;
    }
    return out;
  }

  function _request(op, params, transfer, onProgress) {
    var id = _state.nextId++;
    return new Promise(function (resolve, reject) {
      _state.pending.set(id, { resolve: resolve, reject: reject, onProgress: onProgress });
      _state.worker.postMessage({ id: id, op: op, params: params || {} }, transfer || []);
    });
  }

  async function ensureWorker(baseUrl) {
    if (_state.worker && _state.loaded) return _state.worker;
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

    try {
      await _request('load', { variant: 'st' });
      _state.loaded = true;
      return worker;
    } catch (err) {
      worker.terminate();
      _resetWorker(err);
      throw err;
    }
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
    await ensureWorker(req.baseUrl);
    var rawPos = _parseStlPositions(stlBytes);
    var placed = _placeOnBed(rawPos, _bedCenter(req.machine));

    return _request(
      'slice',
      {
        configs: {
          machine: req.machine,
          process: req.process,
          filaments: [req.filament],
        },
        objects: [
          {
            name: req.filename || 'model.stl',
            mesh: { positions: placed },
          },
        ],
        output: { toolpaths: false },
      },
      [placed.buffer],
      onProgress
    );
  }

  window.RoamForgeWasmSlicer = {
    isAvailable: isAvailable,
    sliceStl: sliceStl,
  };
})();
