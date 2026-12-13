#!/usr/bin/env python3
"""
공공데이터포털(data.go.kr) '보건복지부_전국 장례식장 현황' CSV 파일을
API 키 없이 별길상조 정적 JSON(assets/json/capital-halls.json)으로 병합 변환하는 스크립트.

사용 방법 (API 키 불필요, 완전 무료):
1. https://www.data.go.kr 에서 '전국 장례식장 현황' 파일데이터(CSV) 다운로드
2. 저장소 루트에서 아래 명령 실행:
   python scripts/import_halls_csv.py downloaded_funeral_halls.csv
3. 기존 큐레이션된 주요 장례식장(featured: true, 빈소/안치실 참고 가격 포함)은 유지하면서
   서울·경기·인천 전체 장례식장 목록이 assets/json/capital-halls.json 에 자동 병합됩니다.
4. git commit & push 하면 funeral-halls.html 검색기에 즉시 반영됩니다.
"""

import csv
import datetime
import json
import re
import sys
from pathlib import Path

ROOT_DIR = Path(__file__).resolve().parent.parent
JSON_PATH = ROOT_DIR / "assets" / "json" / "capital-halls.json"

REGION_MAP = {
    "서울": "서울",
    "서울특별시": "서울",
    "경기": "경기",
    "경기도": "경기",
    "인천": "인천",
    "인천광역시": "인천",
}


def normalize_name(name: str) -> str:
    return re.sub(r"[\s\(\)\[\]\-·]", "", name or "").lower()


def detect_type(name: str, pub_flag: str) -> str:
    if any(k in name for k in ("대학", "세브란스", "삼성서울", "서울아산", "성모병원", "길병원")):
        return "대학병원"
    if "공설" in (pub_flag or "") or any(k in name for k in ("의료원", "보라매", "보훈", "일산병원", "시립", "공설")):
        return "공공·시립"
    return "전문·병원"


def read_csv_rows(csv_path: Path):
    for enc in ("utf-8-sig", "cp949", "euc-kr"):
        try:
            with csv_path.open("r", encoding=enc, newline="") as f:
                return list(csv.DictReader(f))
        except UnicodeDecodeError:
            continue
    raise RuntimeError(f"CSV 인코딩을 판별할 수 없습니다: {csv_path}")


def pick(row: dict, *candidates: str) -> str:
    for c in candidates:
        for k, v in row.items():
            if k and c in k.strip() and v:
                return v.strip()
    return ""


def main():
    if len(sys.argv) < 2:
        print("사용법: python scripts/import_halls_csv.py <공공데이터_장례식장.csv>")
        sys.exit(1)

    csv_path = Path(sys.argv[1])
    if not csv_path.exists():
        print(f"오류: 파일을 찾을 수 없습니다 -> {csv_path}")
        sys.exit(1)

    existing_data = json.loads(JSON_PATH.read_text(encoding="utf-8"))
    curated = [h for h in existing_data.get("halls", []) if h.get("featured")]
    seen = {normalize_name(h["name"]): h for h in curated}

    rows = read_csv_rows(csv_path)
    added = 0

    for idx, row in enumerate(rows, start=1):
        sido_raw = pick(row, "시도", "광역")
        region = None
        for key, val in REGION_MAP.items():
            if sido_raw.startswith(key):
                region = val
                break
        if not region:
            continue

        name = pick(row, "시설명", "장례식장명", "업체명")
        if not name:
            continue

        district = pick(row, "시군구", "구군")
        address = pick(row, "도로명주소", "소재지도로명주소", "주소")
        phone = pick(row, "전화번호", "연락처")
        binso_cnt = pick(row, "빈소수", "빈소")
        pub_flag = pick(row, "공사설", "구분")
        parking = pick(row, "주차대수", "주차")

        norm = normalize_name(name)
        if norm in seen:
            if phone and not seen[norm].get("phone"):
                seen[norm]["phone"] = phone
            if address and not seen[norm].get("address"):
                seen[norm]["address"] = address
            continue

        hall_type = detect_type(name, pub_flag)
        default_price = (
            "공공 장례식장 평균 25만 ~ 90만 원대 (e하늘 상세 확인)"
            if hall_type == "공공·시립"
            else "대학병원 평균 45만 ~ 200만 원대 (e하늘 상세 확인)"
            if hall_type == "대학병원"
            else "전문 장례식장 평균 30만 ~ 120만 원대 (e하늘 상세 확인)"
        )

        entry = {
            "id": f"csv-{region}-{idx}",
            "name": name,
            "region": region,
            "district": district or region,
            "type": hall_type,
            "address": address,
            "phone": phone,
            "binsoCount": f"{binso_cnt}실" if binso_cnt.isdigit() else (binso_cnt or "시설 문의"),
            "roomPriceRange": default_price,
            "anchisilPrice": "1일 약 7만 ~ 12만 원 선 (e하늘 상세 확인)",
            "noBinsoNote": f"주차 {parking}대 · 무빈소 가능 여부 사전 확인 권장" if parking else "무빈소·가족장 가능 여부 사전 확인 권장",
            "highlight": f"{region} {district} 소재 {hall_type} 장례식장 (공공데이터 등록 시설)",
            "featured": False,
        }
        curated.append(entry)
        seen[norm] = entry
        added += 1

    existing_data["updatedAt"] = datetime.date.today().isoformat()
    existing_data["totalCount"] = len(curated)
    existing_data["halls"] = curated

    JSON_PATH.write_text(json.dumps(existing_data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"완료: 수도권 장례식장 총 {len(curated)}곳 저장 (CSV 신규 병합 {added}곳) -> {JSON_PATH}")


if __name__ == "__main__":
    main()
