# 0004. 웹 요청을 Cloudflare Tunnel로 받는다

- 날짜: 2026-12-28
- 상태: 결정

## 배경

EC2 한 대에서 frontend(Nginx)와 backend를 실행하고, 도메인과 HTTPS는 Cloudflare가 맡는다. frontend 이미지의 Nginx는 80만 받고 TLS 설정이 없다. Cloudflare에서 EC2까지 요청을 어떻게 넘길지 정해야 했다.

## 결정

Cloudflare Tunnel을 쓴다. EC2의 `cloudflared` 컨테이너가 Cloudflare로 연결을 열어 두고, 요청을 그 연결로 받아 `http://frontend:80`에 넘긴다. EC2 보안 그룹에는 인바운드 규칙을 두지 않는다.

## 검토한 대안

- **Nginx가 직접 HTTPS 처리(Let's Encrypt)**: 가장 흔하지만 80·443을 모두에게 열고 서버 IP가 드러난다. 인증서 발급과 갱신 순서를 다뤄야 하고, 다른 프로젝트에서 갱신 중 Nginx가 멈춘 적이 있다.
- **Cloudflare 프록시 + 80·443 전체 개방**: IP를 알면 Cloudflare를 거치지 않고 접속할 수 있어 DDoS·봇 차단이 적용되지 않는다.
- **Cloudflare 프록시 + 443을 Cloudflare IP로만 허용**: 보안은 비슷하지만 TLS용 컨테이너, Origin 인증서와 개인키, Cloudflare IP 목록을 관리해야 한다.
- **ALB**: 고정비가 들어 쓰지 않는다.

## 감수할 점

- 터널 토큰이 유출되면 다른 서버가 같은 터널에 붙을 수 있다. Parameter Store에 두고, 유출되면 Cloudflare에서 다시 발급한다.
- 도메인의 네임서버를 Cloudflare로 옮겨야 한다.
- Cloudflare가 장애 나면 사이트도 열리지 않는다. Cloudflare 프록시를 쓰는 다른 대안도 같다.
