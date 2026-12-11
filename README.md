# Keccak-f[1600] Hardware Accelerator (v2 — `keccak_top`)

Bộ tăng tốc phần cứng (`Hardware Accelerator`) đa chuẩn họ **Keccak / SHA-3 / SHAKE** viết bằng Verilog HDL, thiết kế theo **kiến trúc datapath hợp nhất 64-bit** tối ưu cho FPGA và tích hợp trực tiếp vào các hệ thống mật mã hậu lượng tử (**CRYSTALS-Dilithium**, **CROSS**).

---

## Tính năng chính

* **Hỗ trợ đầy đủ 10 chuẩn (`mode = 0..9`):**  
  * **Keccak (`pad = 0x01`):** `Keccak-224` (`0`), `Keccak-256` (`1`), `Keccak-384` (`2`), `Keccak-512` (`3`)
  * **SHA-3 / NIST FIPS 202 (`pad = 0x06`):** `SHA3-224` (`4`), `SHA3-256` (`5`), `SHA3-384` (`6`), `SHA3-512` (`7`)
  * **SHAKE XOF (`pad = 0x1F`):** `SHAKE-128` (`8`), `SHAKE-256` (`9`) — vắt ngõ ra liên tục đa block
* **Kiến trúc 64-bit hợp nhất (Single-State Datapath):** Dùng duy nhất **1 thanh ghi `state_reg [1599:0]`** (`1.600` FFs) cho cả 4 pha (lọc/pad *on-the-fly*, XOR absorb, hoán vị 24 vòng, dịch vòng squeeze 0-MUX).
* **Constant-Time &amp; Streaming:** Thực thi cố định **`24` chu kỳ** cho mỗi phép hoán vị `Keccak-f[1600]`, giao tiếp bắt tay hai chiều (`valid`/`ready`), hỗ trợ thông điệp rỗng `0B` qua `in_keep[7:0]` và ngắt đồng bộ tức thì qua `init`.

---

## Cấu trúc mã nguồn

| File                | Vai trò                                                                                              |
| ------------------- | ---------------------------------------------------------------------------------------------------- |
| `keccak_defs.vh`    | Macro `LANE`, hàm xoay `rotl64`, bảng hằng số `Rho` và `RC[0..23]`                                   |
| `keccak_round.v`    | Mạch tổ hợp 1 vòng hoán vị `Keccak-f[1600]` (`Theta`, `Rho`, `Pi`, `Chi`, `Iota`)                    |
| `keccak_datapath.v` | Khối datapath 64-bit hợp nhất (`state_reg[1599:0]`, padding *on-the-fly*, squeeze 0-MUX)             |
| `keccak_ctrl.v`     | FSM 5 trạng thái (`S_IDLE`, `S_ABSORB`, `S_PAD_EXTRA`, `S_PERMUTE`, `S_SQUEEZE`) + bộ đếm `cnt[4:0]` |
| `keccak_top.v`      | Module đỉnh tích hợp hoàn chỉnh giao diện streaming 64-bit                                           |
| `tb_keccak_*.v`     | Bộ testbench đơn vị và tích hợp hệ thống (`tb_keccak_top.v`: **52/52 PASS**)                         |

---

## Giao diện tín hiệu (`keccak_top`)

| Tín hiệu                             | Hướng    | Độ rộng    | Mô tả                                    |
| ------------------------------------ | -------- | ---------- | ---------------------------------------- |
| `clk`, `rst_n`                       | Input    | 1 bit      | Xung nhịp và Reset tích cực mức thấp     |
| `mode`                               | Input    | 4 bit      | Chọn thuật toán (`0..9`)                 |
| `init`                               | Input    | 1 bit      | Xóa đồng bộ để bắt đầu phiên băm mới     |
| `in_data`, `in_keep`                 | Input    | 64 / 8 bit | Dữ liệu nạp 64-bit và mặt nạ byte hợp lệ |
| `in_valid`, `in_last`, `in_ready`    | In / Out | 1 bit      | Bắt tay đầu vào và cờ báo word cuối      |
| `out_data`, `out_valid`, `out_ready` | Out / In | 64 / 1 bit | Dữ liệu xuất 64-bit và bắt tay đầu ra    |
| `done`                               | Output   | 1 bit      | Xung báo hoàn tất phiên băm cố định      |

---

## Kết quả đo đạc thực nghiệm (Intel Cyclone IV E — `EP4CE115F29C7`)

* **Công cụ:** Quartus Prime `25.1.0 Lite Edition` (ràng buộc `.sdc = 20.000 ns` / `50 MHz`) &amp; QuestaSim (**52/52 testcases PASS**, `0` lỗi).

| Nhóm chỉ số                          | Kết quả đo được (`keccak_top` v2)                                                                           |
| ------------------------------------ | ----------------------------------------------------------------------------------------------------------- |
| **Tài nguyên logic**                 | **`7.240 / 114.480` LEs (`6%`)** · **`1.612` FFs (`1%`)** · **`516` LABs (`7%`)** · `0` BRAM / `0` DSP      |
| **Định tuyến &amp; I/O**                 | Avg Interconnect: **`4,9%`** · Total Fan-out: **`33.934`** · I/O: `149 / 529` (`28%`)                       |
| **Tần số tối đa (`Fmax`)**           | **`137,1 MHz`** *(đỉnh từng ghi nhận: `143,1 MHz`)*                                                         |
| **Công suất @ `50 MHz`**             | Total: **`249,74 mW`** (`Core Dynamic: 65,39 mW` · `Static: 99,56 mW` · `I/O: 84,79 mW`, *Confidence: Low*) |
| **Tốc độ hoán vị lõi**               | **`24` chu kỳ** (`0,480 µs` @ 50M · **`0,175 µs`** @ Fmax · **`5,71 Mperms/s`**)                            |
| **Độ trễ gói ngắn (`0B` / `3B`)**    | **`30–34` chu kỳ** (`0,219–0,248 µs` @ Fmax · **`4,03 – 4,57 Mhash/s`**)                                    |
| **Thông lượng `200B` \+ BP**         | **`579,71 – 740,74 Mbps`** (@ 50M) · **`1.589,57 – 2.031,11 Mbps`** (@ `137,1 MHz`)                         |
| **Thông lượng Vắt XOF `200B`**       | **`919,54 Mbps`** (@ 50M) · **`2.521,38 Mbps`** (@ `137,1 MHz`, `87` cyc)                                   |
| **Speedup vs. RISC-V SW (`40 MHz`)** | **`1.418× – 1.425×`** (@ 50M) · **`3.889× – 3.907×`** (@ `137,1 MHz`, vs. `~27.300` cyc SW)                 |
| **Hiệu suất diện tích &amp; Năng lượng** | **`219,55 – 348,26 Mbps/kLE`** (`AT = 0,0046 – 0,0073 kLE·ms`) · **`0,27 – 0,43 nJ/bit`** (@ 50M)           |

---

## Chạy mô phỏng nhanh (QuestaSim)

```
vlog keccak_defs.vh keccak_round.v keccak_datapath.v keccak_ctrl.v keccak_top.v tb_keccak_top.v
vsim -c work.tb_keccak_top -do "run -all; quit -f"

```

*Kết quả kỳ vọng:* `ALL 52 SYSTEM TOP TESTS PASSED (0 ERRORS)!`
