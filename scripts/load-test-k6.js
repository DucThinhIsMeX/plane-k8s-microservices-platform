import http from "k6/http";
import { check, sleep } from "k6";

export const options = {
  stages: [
    { duration: "15s", target: 30 },  // Tang dan len 30 nguoi dung dong thoi
    { duration: "60s", target: 80 },  // Day tai len 80 VUs de kich hoat HPA autoscale
    { duration: "15s", target: 0 },   // Giam tai ve 0
  ],
  thresholds: {
    http_req_failed: ["rate<0.02"],    // Ty le loi duoi 2%
    http_req_duration: ["p(95)<2000"], // 95% request phan hoi duoi 2 giay
  },
};

const BASE_URL = __ENV.TARGET_URL || "http://localhost";

export default function () {
  const homeRes = http.get(`${BASE_URL}/home`);
  check(homeRes, {
    "Home status 200": (r) => r.status === 200,
  });

  const catalogRes = http.get(`${BASE_URL}/catalog`);
  check(catalogRes, {
    "Catalog status 200": (r) => r.status === 200,
  });

  const cartRes = http.get(`${BASE_URL}/cart`);
  check(cartRes, {
    "Cart status 200": (r) => r.status === 200,
  });

  sleep(0.1);
}
