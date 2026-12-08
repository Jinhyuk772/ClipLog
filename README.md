# ClipLog

게임 안에서 일어난 일(전투 · 퀘스트 · 지역 이동 · 위치 · 체력)을 시각과 함께 기록해 두는 WoW Forever 애드온입니다.
녹화 영상과 기록을 나중에 맞출 수 있게 화면 오른쪽 위에 작은 흰 네모가 1분에 한 번쯤 잠깐 뜹니다.

## 설치
WowUp → Get Addons → Install from URL → 이 저장소 주소.

## 녹화할 때
- OBS 파일 이름 형식은 기본값(`%CCYY-%MM-%DD %hh-%mm-%ss`), 녹화 형식은 MKV
- 게임 화면 오른쪽 위가 잘리지 않게 전체를 녹화
- 기록은 로그아웃하거나 `/reload` 할 때 파일로 저장됨

## 기록 파일
`World of Warcraft/_forever_/WTF/Account/<계정>/SavedVariables/ClipLog.lua`

기록은 이 파일에만 남고 어디로도 보내지 않습니다. 공개 채팅(/say · /yell)도 기록하며 `/cliplog chat off` 로 끕니다.
