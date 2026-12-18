/* =====================================================================
   3D 선로관리 — 설정 파일 (이 파일만 고치면 돼요)
   사용설명서.txt 의 2~3단계에서 받은 값을 따옴표 안에 붙여넣으세요.
   ===================================================================== */
window.APP_CONFIG = {
  // [필수] Supabase › Project Settings › API (또는 Connect) 에서 복사
  SUPABASE_URL: "",          // 예: "https://abcdefgh.supabase.co"
  SUPABASE_KEY: "",          // 예: "sb_publishable_..." (anon / publishable 키. service_role 키는 절대 넣지 마세요)

  // [선택] 카카오 지도 JavaScript 키 — 비워 두면 위성(Esri) 지도로 열리고, 앱 설정에서 직원별로 넣을 수도 있어요
  KAKAO_KEY: "",

  // [선택] 브이월드(국토부) 인증키 — 넣으면 항공사진이 더 선명하고 필지 경계가 보여요. 비우면 Esri 위성사진 사용
  VWORLD_KEY: "",

  // [선택] 사진 ZIP 내려받을 때 맨 위 폴더 이름
  TEAM_NAME: "철탑기별사진",

  // [선택] 기록이 없을 때 지도를 처음 보여줄 위치 [위도, 경도] 와 확대 단계
  MAP_CENTER: [36.3, 127.8],
  MAP_ZOOM: 7
};
