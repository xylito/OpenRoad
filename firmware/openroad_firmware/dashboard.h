#ifndef DASHBOARD_H
#define DASHBOARD_H

#include <Arduino.h>

// 모니터링 + 조종 겸용 웹 대시보드 (safari_linetrace_opt/dashboard.html의 UI를 따름).
// - 텔레메트리/로그: WiFi(SSE, /events)로 수신. 보드는 100ms마다 "|RAW| dist rpmL rpmR | action" 한 줄을 보냄.
// - 조종(조이스틱/키보드/LED/비상정지): 같은 WiFi로 /move, /led HTTP 엔드포인트 호출 (BLE 미사용).
const char dashboard_html[] PROGMEM = R"rawhtml(
<!DOCTYPE html>
<html lang="ko">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>Park Jaemin Dashboard</title>
  <style>
    body { background-color: #0e1117; color: #c9d1d9; font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Helvetica, Arial, sans-serif; margin: 0; padding: 20px; display: flex; flex-direction: column; align-items: center; min-height: 100vh; box-sizing: border-box; }
    .container { width: 100%; max-width: 800px; display: flex; flex-direction: column; gap: 20px; }
    header { display: flex; justify-content: space-between; align-items: center; border-bottom: 1px solid #21262d; padding-bottom: 10px; }
    h1 { margin: 0; font-size: 22px; color: #58a6ff; display: flex; align-items: center; gap: 10px; }
    .status-badge { background-color: #da3637; color: white; padding: 4px 10px; border-radius: 12px; font-size: 12px; font-weight: bold; transition: background-color 0.3s ease; }
    .grid { display: grid; grid-template-columns: 1fr 1fr; gap: 15px; }
    @media (max-width: 600px) { .grid { grid-template-columns: 1fr; } }
    .card { background-color: #161b22; border: 1px solid #30363d; border-radius: 8px; padding: 15px; display: flex; flex-direction: column; justify-content: space-between; }
    .card-title { font-size: 13px; color: #8b949e; margin-bottom: 15px; text-transform: uppercase; font-weight: bold; letter-spacing: 0.5px; }
    .action-val { font-size: 32px; color: #ff7b72; font-weight: bold; text-align: center; margin: auto 0; text-shadow: 0 0 10px rgba(255,123,114,0.2); }
    .sensor-values { display: flex; justify-content: space-around; }
    .sensor-box { display: flex; flex-direction: column; align-items: center; gap: 8px; }
    .sensor-label { font-size: 11px; color: #8b949e; font-weight: bold; }
    .sensor-num { color: #58a6ff; font-weight: bold; font-family: monospace; font-size: 15px; }
    .sensor-bar { width: 30px; height: 120px; background-color: #21262d; border-radius: 6px; overflow: hidden; display: flex; align-items: flex-end; border: 1px solid #30363d; }
    .sensor-fill { width: 100%; background-color: #58a6ff; transition: height 0.05s ease; box-shadow: 0 0 8px rgba(88,166,255,0.5); }
    .terminal { background-color: #010409; border: 1px solid #30363d; border-radius: 8px; height: 300px; font-family: "SFMono-Regular", Consolas, "Liberation Mono", Menlo, monospace; font-size: 12px; padding: 15px; overflow-y: auto; white-space: pre-wrap; line-height: 1.6; color: #7eea00; box-shadow: inset 0 0 15px rgba(0,0,0,0.8); }
    .terminal::-webkit-scrollbar { width: 8px; }
    .terminal::-webkit-scrollbar-track { background: #010409; }
    .terminal::-webkit-scrollbar-thumb { background: #21262d; border-radius: 4px; }

    /* 하단 영역: 좌측 조종 UI + 우측 터미널 */
    .bottom-grid { display: grid; grid-template-columns: 300px 1fr; gap: 15px; align-items: stretch; }
    @media (max-width: 700px) { .bottom-grid { grid-template-columns: 1fr; } }
    .control-panel { background-color: #161b22; border: 1px solid #30363d; border-radius: 8px; padding: 15px; display: flex; flex-direction: column; align-items: center; gap: 12px; }
    .joystick-zone { position: relative; width: 180px; height: 180px; border-radius: 50%; background: radial-gradient(circle, rgba(88,166,255,0.08) 0%, transparent 70%); border: 2px solid #30363d; touch-action: none; }
    .joystick-knob { width: 54px; height: 54px; border-radius: 50%; background: linear-gradient(135deg, #1f6feb, #58a6ff); position: absolute; left: 50%; top: 50%; transform: translate(-50%, -50%); pointer-events: none; box-shadow: 0 4px 16px rgba(31,111,235,0.4); }
    .speed-line { font-family: monospace; color: #fff; font-weight: bold; font-size: 13px; }
    .ctrl-row { display: flex; gap: 8px; flex-wrap: wrap; justify-content: center; }
    .btn { padding: 8px 12px; border-radius: 6px; border: 1px solid #30363d; background-color: #21262d; color: #c9d1d9; font-weight: bold; cursor: pointer; font-size: 12px; transition: all 0.2s ease; }
    .btn:hover { background-color: #30363d; }
    .btn.stop { background-color: #da3637; border-color: #da3637; color: #fff; }
    .btn.led.on { background-color: #1f6feb; border-color: #58a6ff; color: #fff; }
    .kbd-hint { font-size: 11px; color: #8b949e; text-align: center; }

    /* OTA 오버레이 (opt와 동일) */
    .ota-overlay { position: fixed; inset: 0; display: none; align-items: center; justify-content: center; background: rgba(14,17,23,0.78); backdrop-filter: blur(4px); z-index: 1000; }
    .ota-panel { display: flex; flex-direction: column; align-items: center; gap: 14px; padding: 24px 28px; border-radius: 14px; background: #161b22; border: 1px solid #30363d; box-shadow: 0 12px 40px rgba(0,0,0,0.45); text-align: center; }
    .ota-spinner { width: 42px; height: 42px; border-radius: 50%; border: 4px solid #30363d; border-top-color: #58a6ff; animation: ota-spin 0.9s linear infinite; }
    .ota-title { color: #c9d1d9; font-size: 18px; font-weight: 700; }
    .ota-subtitle { color: #8b949e; font-size: 13px; line-height: 1.4; max-width: 280px; }
    .ota-progress { width: 240px; display: flex; flex-direction: column; gap: 8px; align-items: center; }
    .ota-progress-track { width: 100%; height: 8px; border-radius: 999px; overflow: hidden; background: #30363d; }
    .ota-progress-bar { width: 0%; height: 100%; border-radius: inherit; background: linear-gradient(90deg, #58a6ff, #7ee787); transition: width 0.15s linear; }
    .ota-progress-text { color: #c9d1d9; font-size: 12px; font-weight: 600; }
    .ui-disabled { pointer-events: none; opacity: 0.45 !important; filter: grayscale(0.25); }
    @keyframes ota-spin { from { transform: rotate(0deg); } to { transform: rotate(360deg); } }
  </style>
</head>
<body>
  <div id="ota-overlay" class="ota-overlay" aria-hidden="true">
    <div class="ota-panel">
      <div class="ota-spinner"></div>
      <div class="ota-title">OTA Uploading...</div>
      <div class="ota-subtitle">대시보드와 제어 버튼이 잠시 비활성화됩니다.</div>
      <div class="ota-progress">
        <div class="ota-progress-track"><div id="ota-progress-bar" class="ota-progress-bar"></div></div>
        <div id="ota-progress-text" class="ota-progress-text">0%</div>
      </div>
    </div>
  </div>

  <div class="container">
    <header>
      <h1>🚗 OpenRoad Dashboard</h1>
      <div style="display: flex; align-items: center; gap: 8px;">
        <span id="ota-badge" style="display: none; background-color: #21262d; border: 1px solid #30363d; color: #8b949e; padding: 4px 10px; border-radius: 12px; font-size: 12px; font-weight: bold;"></span>
        <span class="status-badge" id="conn-status">CONNECTING</span>
      </div>
    </header>

    <div class="grid">
      <div class="card">
        <div class="card-title">Current Action</div>
        <div style="text-align: center; margin: 15px 0; display: flex; align-items: center; justify-content: center; height: 100px;">
          <img id="car-img" src="data:image/svg+xml;base64,PHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCA2NCA2NCIgd2lkdGg9IjkwIiBoZWlnaHQ9IjkwIj48ZyBmaWxsPSIjNThhNmZmIj48cmVjdCB4PSIyMCIgeT0iOCIgd2lkdGg9IjI0IiBoZWlnaHQ9IjQ4IiByeD0iNiIvPjxyZWN0IHg9IjE0IiB5PSIxNiIgd2lkdGg9IjYiIGhlaWdodD0iMTIiIHJ4PSIyIi8+PHJlY3QgeD0iNDQgd清洁yPSIxNiIgd2lkdGg9IjYiIGhlaWdodD0iMTIiIHJ4PSIyIi8+PHJlY3QgeD0iMTQiIHk9IjM2IiB3aWR0aD0iYiIgaGVpZ2h0PSIxMiIgcng9IjIiLz48cmVjdCB4PSI0NCIgeT0iMzYiIHdpZHRoPSI2IiBoZWlnaHQ9IjEyIiByeD0iMiIvPjwvZz48cmVjdCB4PSIyNCIgeT0iMTQiIHdpZHRoPSIxNiIgaGVpZ2h0PSIxMCIgcng9IjIiIGZpbGw9IiMwZTExMTciLz48L3N2Zz4=" style="max-width: 100%; max-height: 100%; object-fit: contain; transition: transform 0.3s ease, opacity 0.3s ease; opacity: 0.5;" />
        </div>
        <div class="action-val" id="action-text">WAITING</div>
      </div>
      <div class="card">
        <div class="card-title">Sensors</div>
        <div class="sensor-values">
          <div class="sensor-box">
            <span class="sensor-label">DISTANCE</span>
            <div class="sensor-bar"><div class="sensor-fill" id="bar-D" style="height: 0%"></div></div>
            <span class="sensor-num" id="val-D">-- cm</span>
          </div>
          <div class="sensor-box">
            <span class="sensor-label">RPM L</span>
            <div class="sensor-bar"><div class="sensor-fill" id="bar-L" style="height: 0%"></div></div>
            <span class="sensor-num" id="val-L">0</span>
          </div>
          <div class="sensor-box">
            <span class="sensor-label">RPM R</span>
            <div class="sensor-bar"><div class="sensor-fill" id="bar-R" style="height: 0%"></div></div>
            <span class="sensor-num" id="val-R">0</span>
          </div>
        </div>
      </div>

      <!-- Remote Mode & Settings Card (Syncs with Mobile App) -->
      <div class="card" style="grid-column: span 2;">
        <div class="card-title">⚙️ 원격 모드 및 조종 설정 (Remote Mode & Sync)</div>
        <div style="display: flex; flex-wrap: wrap; gap: 15px; justify-content: space-between; align-items: center; margin-bottom: 12px;">
          <!-- Mode Selectors -->
          <div style="display: flex; gap: 6px; flex-wrap: wrap;">
            <button class="btn" id="mode-MANUAL" onclick="setMode('MANUAL')">MANUAL</button>
            <button class="btn" id="mode-TILT" onclick="setMode('TILT')">📱 기울기 조종</button>
            <button class="btn" id="mode-AUTO" onclick="setMode('AUTO')">🤖 자율주행</button>
            <button class="btn" id="mode-YOLO" onclick="setMode('YOLO')">📷 YOLO 추종</button>
          </div>
          <!-- Target Link Status -->
          <div id="device-link-alert" style="color: #ff7b72; font-weight: bold; font-size: 13px; display: none; padding: 4px 8px; border: 1px solid #ff7b72; border-radius: 6px; background-color: rgba(255,123,114,0.05);">
            ⚠️ 센서/YOLO 연동 기기: [스마트폰/BLE]
          </div>
        </div>
        <div style="height: 1px; background-color: #21262d; margin: 10px 0;"></div>
        
        <div style="display: grid; grid-template-columns: repeat(auto-fit, minmax(280px, 1fr)); gap: 20px;">
          <!-- Obstacle Settings -->
          <div>
            <div style="font-size: 12px; color: #8b949e; margin-bottom: 8px; font-weight: bold;">🤖 회피 주행 설정</div>
            <div style="display: flex; align-items: center; gap: 10px; margin-bottom: 8px;">
              <span style="font-size: 12px; width: 60px;">감지 거리:</span>
              <input type="range" id="avoid-dist-slider" min="10" max="100" step="5" style="flex: 1; accent-color: #58a6ff;" onchange="updateAvoidSettings()">
              <span id="avoid-dist-val" style="font-size: 12px; font-weight: bold; color: #58a6ff; width: 45px; text-align: right;">30cm</span>
            </div>
            <div style="display: flex; align-items: center; gap: 10px;">
              <span style="font-size: 12px; width: 60px;">회피 동작:</span>
              <select id="avoid-behavior-select" style="background: #21262d; color: white; border: 1px solid #30363d; padding: 4px 8px; border-radius: 4px; font-size: 12px; flex: 1;" onchange="updateAvoidSettings()">
                <option value="Reverse">후진 (Reverse)</option>
                <option value="Left">좌회전 (Turn Left)</option>
                <option value="Right">우회전 (Turn Right)</option>
                <option value="Random">무작위 (Random)</option>
              </select>
            </div>
          </div>

          <!-- Camera stream panel -->
          <div>
            <div style="font-size: 12px; color: #8b949e; margin-bottom: 8px; font-weight: bold;">📷 스마트폰 YOLO 실시간 비디오 (Wi-Fi 스트림)</div>
            <div style="display: flex; gap: 8px; margin-bottom: 6px;">
              <input type="text" id="phone-ip-input" placeholder="스마트폰 IP:포트 (예: 192.168.1.15:8080)" style="flex: 1; background: #21262d; border: 1px solid #30363d; border-radius: 4px; padding: 6px; color: white; font-size: 12px;">
              <button class="btn" onclick="connectCameraStream()">연동</button>
            </div>
            <div style="font-size: 10px; color: #8b949e;">* 스마트폰 앱의 YOLO 모드를 켜고 스마트폰 로컬 스트리밍 포트를 입력하세요.</div>
          </div>
        </div>

        <!-- MJPEG Camera Stream Output Container -->
        <div id="mjpeg-container" style="display: none; margin-top: 15px; border: 1px solid #30363d; border-radius: 8px; overflow: hidden; background-color: #010409; text-align: center; position: relative;">
          <img id="mjpeg-stream" style="max-width: 100%; height: 260px; object-fit: contain; background-color: black;" />
          <button class="btn" style="position: absolute; top: 10px; right: 10px; padding: 4px 8px; background: rgba(0,0,0,0.7); border-color: #da3637; color: white;" onclick="closeCameraStream()">❌ 끄기</button>
        </div>
      </div>
    </div>

    <div style="display: flex; justify-content: space-between; align-items: center; margin-bottom: 8px; margin-top: 5px; flex-wrap: wrap; gap: 10px;">
      <span style="font-size: 13px; color: #8b949e; font-weight: bold; text-transform: uppercase; letter-spacing: 0.5px;">Control &amp; Terminal</span>
      <div style="display: flex; gap: 8px; align-items: center;">
        <button id="btn-autoscroll" title="자동 스크롤 켜기/끄기" style="background: #21262d; border: 1px solid #30363d; padding: 0; border-radius: 6px; cursor: pointer; color: #c9d1d9; width: 32px; height: 32px; display: flex; align-items: center; justify-content: center; transition: all 0.2s ease;">
          <svg xmlns="http://www.w3.org/2000/svg" width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round"><line x1="12" y1="5" x2="12" y2="19"></line><polyline points="19 12 12 19 5 12"></polyline></svg>
        </button>
        <button id="btn-timestamp" title="타임스탬프 켜기/끄기" style="background: #21262d; border: 1px solid #30363d; padding: 0; border-radius: 6px; cursor: pointer; color: #c9d1d9; width: 32px; height: 32px; display: flex; align-items: center; justify-content: center; transition: all 0.2s ease;">
          <svg xmlns="http://www.w3.org/2000/svg" width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="10"></circle><polyline points="12 6 12 12 16 14"></polyline></svg>
        </button>
        <button id="btn-clear" title="로그 지우기" style="background: #21262d; border: 1px solid #30363d; padding: 0; border-radius: 6px; cursor: pointer; color: #c9d1d9; width: 32px; height: 32px; display: flex; align-items: center; justify-content: center; transition: all 0.2s ease;">
          <svg xmlns="http://www.w3.org/2000/svg" width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round"><polyline points="3 6 5 6 21 6"></polyline><path d="M19 6v14a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2V6m3 0V4a2 2 0 0 1 2-2h4a2 2 0 0 1 2 2v2"></path><line x1="10" y1="11" x2="10" y2="17"></line><line x1="14" y1="11" x2="14" y2="17"></line></svg>
        </button>
      </div>
    </div>

    <div class="bottom-grid">
      <div class="control-panel" id="control-panel">
        <div class="ctrl-row">
          <button class="btn stop" onclick="emergencyStop()">⛔ 정지</button>
          <button class="btn led" id="btnLedL" onclick="toggleLed('left')">◀ 좌 LED</button>
          <button class="btn led" id="btnLedR" onclick="toggleLed('right')">우 LED ▶</button>
        </div>
        <div class="joystick-zone" id="joystickZone">
          <div class="joystick-knob" id="joystickKnob"></div>
        </div>
        <div class="speed-line">L: <span id="speedL">0</span> &nbsp; R: <span id="speedR">0</span></div>
        <div class="kbd-hint">WASD / 방향키 조종 · Space 정지</div>
      </div>
      <div class="terminal" id="term-log">Initializing terminal connection...</div>
    </div>
  </div>

  <footer style="text-align: center; margin-top: auto; padding-top: 10px; padding-bottom: 10px; font-size: 12px; color: #484f58; border-top: 1px solid #21262d; width: 100%; max-width: 800px;">
    &copy; 2026 Park Jaemin | Powered by DORO Inc.
  </footer>

  <script>
    const term = document.getElementById("term-log");
    const valD = document.getElementById("val-D");
    const valL = document.getElementById("val-L");
    const valR = document.getElementById("val-R");
    const barD = document.getElementById("bar-D");
    const barL = document.getElementById("bar-L");
    const barR = document.getElementById("bar-R");
    const actText = document.getElementById("action-text");
    const carImg = document.getElementById("car-img");
    const status = document.getElementById("conn-status");
    const otaOverlay = document.getElementById("ota-overlay");
    const otaProgressBar = document.getElementById("ota-progress-bar");
    const otaProgressText = document.getElementById("ota-progress-text");

    let source = null, reconnectTimer = null, reconnectDelay = 1000;
    let otaProgressTimer = null, otaProgressStart = 0, otaState = "idle";

    let allLogs = [];
    let autoScroll = true, showTimestamp = false;
    let currentMode = "MANUAL";

    const btnAutoScroll = document.getElementById("btn-autoscroll");
    const btnTimestamp = document.getElementById("btn-timestamp");
    const btnClear = document.getElementById("btn-clear");

    // ---------- OTA UI ----------
    function setOtaUi(active) {
      otaOverlay.style.display = active ? "flex" : "none";
      otaOverlay.setAttribute("aria-hidden", active ? "false" : "true");
      document.getElementById("control-panel").classList.toggle("ui-disabled", active);
    }
    function setOtaProgress(p) {
      const c = Math.max(0, Math.min(100, p));
      otaProgressBar.style.width = c + "%";
      otaProgressText.textContent = c + "%";
    }
    function stopOtaProgress() { if (otaProgressTimer) { clearInterval(otaProgressTimer); otaProgressTimer = null; } }
    // 실제 진행률(OTA:PROGRESS)이 안 올 때를 대비한 추정 애니메이션 (opt와 동일)
    function startOtaProgress() {
      stopOtaProgress();
      otaProgressStart = performance.now();
      setOtaProgress(0);
      otaProgressTimer = setInterval(() => {
        const elapsed = performance.now() - otaProgressStart;
        setOtaProgress(Math.floor((1 - Math.exp(-elapsed / 8000)) * 92));
      }, 120);
    }

    // ---------- SSE 재연결 (지수 백오프) ----------
    function scheduleReconnect() {
      if (reconnectTimer) return;
      reconnectTimer = setTimeout(() => { reconnectTimer = null; connectEventSource(); }, reconnectDelay);
      reconnectDelay = Math.min(reconnectDelay * 2, 10000);
    }

    function connectEventSource() {
      if (source) source.close();
      source = new EventSource("/events");

      source.onopen = () => {
        stopOtaProgress();
        reconnectDelay = 1000;
        otaState = "connected";
        status.textContent = "CONNECTED";
        status.style.backgroundColor = "#238636";
        setOtaUi(false);
        document.getElementById("ota-badge").style.display = "none";
        allLogs = [getTimestamp() + " --- Web Terminal Connected ---"];
        renderLogs();
      };

      source.onerror = () => {
        if (otaState === "uploading") {
          status.textContent = "OTA UPLOADING";
          status.style.backgroundColor = "#d29922";
          setOtaUi(true);
        } else {
          status.textContent = "DISCONNECTED";
          status.style.backgroundColor = "#da3637";
          setOtaUi(false);
        }
        scheduleReconnect();
      };

      source.onmessage = (e) => {
        const data = e.data;

        // OTA 상태 메시지 (보드가 sendTelemetry로 보냄)
        if (data.startsWith("OTA:")) { handleOta(data.substring(4)); return; }
        if (data.startsWith("STATE:")) { handleState(data.substring(6)); return; }

        const rawLine = getTimestamp() + " " + data;
        allLogs.push(rawLine);
        appendSingleLog(rawLine);
        parseSensors(data);
        return;
      };
    }

    function handleOta(payload) {
      const otaBadge = document.getElementById("ota-badge");
      if (payload === "START") {
        otaState = "uploading";
        status.textContent = "OTA UPLOADING";
        status.style.backgroundColor = "#d29922";
        setOtaUi(true);
        startOtaProgress();
        otaBadge.textContent = "OTA UPLOADING...";
        otaBadge.style.display = "inline-block";
        otaBadge.style.backgroundColor = "#d29922";
        otaBadge.style.color = "#0e1117";
      } else if (payload.startsWith("PROGRESS:")) {
        stopOtaProgress(); // 실제 진행률이 오면 추정 애니메이션 멈춤
        setOtaProgress(parseInt(payload.substring(9)));
      } else if (payload.startsWith("DONE:")) {
        otaState = "connected";
        setOtaProgress(100);
      } else if (payload.startsWith("ERROR:")) {
        otaState = "connected";
        stopOtaProgress();
        setOtaUi(false);
        otaBadge.textContent = "OTA ERROR " + payload.substring(6);
        otaBadge.style.backgroundColor = "#da3637";
        otaBadge.style.color = "#fff";
        otaBadge.style.display = "inline-block";
      } else if (payload.startsWith("LAST:")) {
        const dur = payload.substring(5).trim();
        if (parseFloat(dur) > 0) {
          otaBadge.textContent = "Last OTA: " + dur + "s";
          otaBadge.style.display = "inline-block";
          otaBadge.style.backgroundColor = "#21262d";
          otaBadge.style.borderColor = "#30363d";
          otaBadge.style.color = "#8b949e";
        }
      }
    }

    // STATE:mode,threshold,behavior,ledL,ledR 동기화 수신 처리
    function handleState(payload) {
      const parts = payload.split(",");
      if (parts.length < 5) return;
      currentMode = parts[0].trim();
      const threshold = parseInt(parts[1]);
      const behavior = parts[2].trim();
      const ledL = parseInt(parts[3]) !== 0;
      const ledR = parseInt(parts[4]) !== 0;

      // 1. 모드 버튼 활성 스타일 업데이트
      ["MANUAL", "TILT", "AUTO", "YOLO"].forEach(m => {
        const btn = document.getElementById("mode-" + m);
        if (btn) {
          if (m === currentMode) {
            btn.style.backgroundColor = "#1f6feb";
            btn.style.borderColor = "#58a6ff";
            btn.style.color = "#fff";
          } else {
            btn.style.backgroundColor = "#21262d";
            btn.style.borderColor = "#30363d";
            btn.style.color = "#c9d1d9";
          }
        }
      });

      // 2. 센서 연동 경고 문구 분기 노출 (TILT 또는 YOLO 모드일 때만 활성화)
      const devAlert = document.getElementById("device-link-alert");
      if (currentMode === "TILT" || currentMode === "YOLO") {
        devAlert.style.display = "inline-block";
      } else {
        devAlert.style.display = "none";
      }

      // 3. 수동 제어 차단 잠금 처리 (MANUAL 모드가 아니면 조이스틱/키보드 비활성화)
      const ctrlPanel = document.getElementById("control-panel");
      if (currentMode === "MANUAL") {
        ctrlPanel.classList.remove("ui-disabled");
      } else {
        ctrlPanel.classList.add("ui-disabled");
        // 모터를 바로 정지상태로 UI 갱신
        motorL = 0; motorR = 0;
        updateSpeedDisplay();
      }

      // 4. 회피 값 UI 동기화
      document.getElementById("avoid-dist-slider").value = threshold;
      document.getElementById("avoid-dist-val").textContent = threshold + "cm";
      document.getElementById("avoid-behavior-select").value = behavior;

      // 5. LED 버튼 UI 동기화
      ledLeft = ledL ? 1 : 0;
      ledRight = ledR ? 1 : 0;
      document.getElementById("btnLedL").classList.toggle("on", ledL);
      document.getElementById("btnLedR").classList.toggle("on", ledR);
    }

    // ---------- HTTP 상태 전송 ----------
    function setMode(modeVal) {
      fetch("/mode?val=" + modeVal).catch(() => {});
    }

    function updateAvoidSettings() {
      const dist = document.getElementById("avoid-dist-slider").value;
      const behavior = document.getElementById("avoid-behavior-select").value;
      fetch("/avoid?t=" + dist + "&b=" + behavior).catch(() => {});
    }

    // 스마트폰 YOLO 비디오 스트림 연동
    function connectCameraStream() {
      const ip = document.getElementById("phone-ip-input").value.trim();
      if (!ip) return;
      let url = ip;
      if (!url.startsWith("http://") && !url.startsWith("https://")) {
        url = "http://" + url;
      }
      document.getElementById("mjpeg-stream").src = url;
      document.getElementById("mjpeg-container").style.display = "block";
    }

    function closeCameraStream() {
      document.getElementById("mjpeg-stream").src = "";
      document.getElementById("mjpeg-container").style.display = "none";
    }

    // "|RAW| dist rpmL rpmR | action" 파싱
    function parseSensors(data) {
      const m = data.match(/\|RAW\|\s*(-?\d+)\s+(-?\d+)\s+(-?\d+)\s*\|\s*(.+)/);
      if (!m) return;
      const dist = parseInt(m[1]), rpmL = parseInt(m[2]), rpmR = parseInt(m[3]);
      const action = m[4].trim();

      valD.textContent = dist + " cm";
      valL.textContent = rpmL;
      valR.textContent = rpmR;
      barD.style.height = Math.min(100, Math.max(0, (dist / 400 * 100))) + "%";
      barL.style.height = Math.min(100, Math.max(0, (Math.abs(rpmL) / 300 * 100))) + "%";
      barR.style.height = Math.min(100, Math.max(0, (Math.abs(rpmR) / 300 * 100))) + "%";

      actText.textContent = action;
      let angle = 0, translateY = 0, opacity = 1.0;
      if (action === "직진") { angle = 0; }
      else if (action === "후진") { angle = 0; translateY = 15; }
      else if (action === "좌회전") { angle = -35; }
      else if (action === "좌회전 더") { angle = -70; }
      else if (action === "우회전") { angle = 35; }
      else if (action === "우회전 더") { angle = 70; }
      else { opacity = 0.5; } // 정지/WAITING
      carImg.style.transform = "rotate(" + angle + "deg) translateY(" + translateY + "px)";
      carImg.style.opacity = opacity;
    }

    // ---------- 터미널 ----------
    function stripTs(line) {
      if (!showTimestamp && line.startsWith("[") && line.indexOf("]") === 12) return line.substring(14);
      return line;
    }
    function renderLogs() {
      term.innerHTML = "";
      allLogs.forEach(line => {
        const div = document.createElement("div");
        div.textContent = stripTs(line);
        term.appendChild(div);
      });
      if (autoScroll) term.scrollTop = term.scrollHeight;
    }
    function appendSingleLog(line) {
      const div = document.createElement("div");
      div.textContent = stripTs(line);
      term.appendChild(div);
      if (autoScroll) term.scrollTop = term.scrollHeight;
    }
    function updateButtonStates() {
      btnAutoScroll.style.opacity = autoScroll ? "1.0" : "0.4";
      btnAutoScroll.style.borderColor = autoScroll ? "#58a6ff" : "#30363d";
      btnTimestamp.style.opacity = showTimestamp ? "1.0" : "0.4";
      btnTimestamp.style.borderColor = showTimestamp ? "#58a6ff" : "#30363d";
    }
    btnAutoScroll.addEventListener("click", () => { autoScroll = !autoScroll; updateButtonStates(); if (autoScroll) term.scrollTop = term.scrollHeight; });
    btnTimestamp.addEventListener("click", () => { showTimestamp = !showTimestamp; updateButtonStates(); renderLogs(); });
    btnClear.addEventListener("click", () => { allLogs = []; renderLogs(); });
    updateButtonStates();

    function getTimestamp() {
      const n = new Date();
      const p = (x, l) => x.toString().padStart(l, "0");
      return "[" + p(n.getHours(),2) + ":" + p(n.getMinutes(),2) + ":" + p(n.getSeconds(),2) + "." + p(Math.floor(n.getMilliseconds()/10),2) + "]";
    }

    // ---------- HTTP 조종 ----------
    let motorL = 0, motorR = 0, ledLeft = 0, ledRight = 0;
    let lastSentL = null, lastSentR = null;
    const CMD_INTERVAL = 100;
    function sendMove(l, r) { fetch("/move?l=" + l + "&r=" + r).catch(() => {}); }
    function sendLed(l, r) { fetch("/led?l=" + l + "&r=" + r).catch(() => {}); }
    function updateSpeedDisplay() { document.getElementById("speedL").textContent = motorL; document.getElementById("speedR").textContent = motorR; }
    
    // 조이스틱/키 조작 송신 주기 루프
    setInterval(() => {
      if (otaState !== "uploading" && currentMode === "MANUAL") {
        computeMotorFromKeys();
        if (motorL !== lastSentL || motorR !== lastSentR) {
          sendMove(motorL, motorR);
          lastSentL = motorL;
          lastSentR = motorR;
          updateSpeedDisplay();
        }
      }
    }, CMD_INTERVAL);

    function emergencyStop() {
      motorL = 0; motorR = 0;
      lastSentL = 0; lastSentR = 0;
      for (const k in keys) keys[k] = false;
      sendMove(0, 0);
      updateSpeedDisplay();
      resetJoystick();
    }
    function toggleLed(side) {
      if (side === "left") { ledLeft = ledLeft ? 0 : 1; document.getElementById("btnLedL").classList.toggle("on", !!ledLeft); }
      else { ledRight = ledRight ? 0 : 1; document.getElementById("btnLedR").classList.toggle("on", !!ledRight); }
      sendLed(ledLeft, ledRight);
    }

    const keys = {};
    function computeMotorFromKeys() {
      if (joystickActive) return;
      let y = 0, x = 0;
      if (keys["KeyW"] || keys["ArrowUp"]) y += 1;
      if (keys["KeyS"] || keys["ArrowDown"]) y -= 1;
      if (keys["KeyD"] || keys["ArrowRight"]) x += 1;
      if (keys["KeyA"] || keys["ArrowLeft"]) x -= 1;
      motorL = Math.max(-255, Math.min(255, Math.round((y + x) * 255)));
      motorR = Math.max(-255, Math.min(255, Math.round((y - x) * 255)));
    }
    document.addEventListener("keydown", (e) => { if (e.repeat) return; keys[e.code] = true; if (e.code === "Space") { e.preventDefault(); emergencyStop(); } });
    document.addEventListener("keyup", (e) => { keys[e.code] = false; });

    const joystickZone = document.getElementById("joystickZone");
    const joystickKnob = document.getElementById("joystickKnob");
    let joystickActive = false, joyCenter = { x: 0, y: 0 }, joyRadius = 0;
    function getJoystickMetrics() { const r = joystickZone.getBoundingClientRect(); joyCenter.x = r.left + r.width/2; joyCenter.y = r.top + r.height/2; joyRadius = r.width/2 - 27; }
    function handleJoystickMove(cx, cy) {
      getJoystickMetrics();
      let dx = cx - joyCenter.x, dy = cy - joyCenter.y, dist = Math.sqrt(dx*dx + dy*dy);
      if (dist > joyRadius) { dx = dx/dist*joyRadius; dy = dy/dist*joyRadius; }
      joystickKnob.style.left = "calc(50% + " + dx + "px)";
      joystickKnob.style.top = "calc(50% + " + dy + "px)";
      const px = dx/joyRadius, py = -dy/joyRadius;
      motorL = Math.max(-255, Math.min(255, Math.round((py + px) * 255)));
      motorR = Math.max(-255, Math.min(255, Math.round((py - px) * 255)));
    }
    function resetJoystick() { joystickKnob.style.left = "50%"; joystickKnob.style.top = "50%"; joystickActive = false; motorL = 0; motorR = 0; updateSpeedDisplay(); }
    joystickZone.addEventListener("mousedown", (e) => { if (currentMode !== "MANUAL") return; joystickActive = true; handleJoystickMove(e.clientX, e.clientY); });
    document.addEventListener("mousemove", (e) => { if (joystickActive) handleJoystickMove(e.clientX, e.clientY); });
    document.addEventListener("mouseup", () => { if (joystickActive) resetJoystick(); });
    joystickZone.addEventListener("touchstart", (e) => { if (currentMode !== "MANUAL") return; e.preventDefault(); joystickActive = true; const t = e.touches[0]; handleJoystickMove(t.clientX, t.clientY); }, { passive: false });
    document.addEventListener("touchmove", (e) => { if (!joystickActive) return; e.preventDefault(); const t = e.touches[0]; handleJoystickMove(t.clientX, t.clientY); }, { passive: false });
    document.addEventListener("touchend", () => { if (joystickActive) resetJoystick(); });

    connectEventSource();
  </script>
</body>
</html>
)rawhtml";

#endif
