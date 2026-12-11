// ============================================================================
// Module: keccak_datapath
// Description: Khối xử lý dữ liệu hợp nhất sở hữu 1 thanh ghi 1600-bit duy nhất.
//              Tích hợp Pad & Mask 64-bit on-the-fly, Absorb, Permute (keccak_round)
//              và Squeeze xoay vòng vùng Rate (0-MUX ở ngõ ra).
// ============================================================================

module keccak_datapath (
    input  wire        clk,
    input  wire        rst_n,

    // Cấu hình chế độ (đồng bộ chuẩn với v1)
    input  wire [3:0]  mode,

    // Kênh dữ liệu nạp 64-bit
    input  wire [63:0] in_data,
    input  wire [7:0]  in_keep,
    input  wire        in_last,

    // Tín hiệu điều khiển từ FSM (keccak_ctrl)
    input  wire        cmd_clear,         // Xóa sạch state_reg (khi init = 1)
    input  wire        cmd_absorb,        // XOR word đã qua Pad/Mask vào L[word_idx]
    input  wire        cmd_pad_only,      // XOR riêng pad_byte vào L[word_idx] (tràn word 8B)
    input  wire        cmd_pad_end,       // XOR 0x80 vào MSB của lane cuối vùng Rate
    input  wire        cmd_permute,       // Cập nhật state_reg <= round_out
    input  wire        cmd_squeeze_shift, // Xoay vòng vùng Rate sang trái/xuống 1 lane
    input  wire [4:0]  word_idx,          // Chỉ số lane (0..20) khi Absorb / Pad
    input  wire [4:0]  round_idx,         // Chỉ số vòng (0..23) cho keccak_round

    // Phản hồi trạng thái Pad về FSM
    output reg         pad_in_word,       // 1: Đã chèn được pad_byte ngay trong word hiện tại
    output wire [4:0]  rate_words_out,    // Số word 64-bit của Rate theo mode

    // Kênh dữ liệu xuất 64-bit (nối cứng L[0], không MUX)
    output wire [63:0] out_data
);

    // ========================================================================
    // 1. Thanh ghi trạng thái 1600-bit DUY NHẤT & Kết nối keccak_round
    // ========================================================================
    reg  [1599:0] state_reg;
    wire [1599:0] round_out;

    keccak_round u_round (
        .round_in  (state_reg),
        .round_idx (round_idx),
        .round_out (round_out)
    );

    // Ngõ ra 64-bit nối cứng vào Lane 0 (triệt tiêu hoàn toàn MUX 168-vào-1)
    assign out_data = state_reg[63:0];

    // ========================================================================
    // 2. Giải mã Mode -> rate_words (số lane 64-bit) và pad_byte
    // ========================================================================
    reg [4:0] rate_words;
    reg [7:0] pad_byte;

    always @(*) begin
        case (mode)
            4'd0:    begin rate_words = 5'd18; pad_byte = 8'h01; end // Keccak-224 (144B)
            4'd1:    begin rate_words = 5'd17; pad_byte = 8'h01; end // Keccak-256 (136B)
            4'd2:    begin rate_words = 5'd13; pad_byte = 8'h01; end // Keccak-384 (104B)
            4'd3:    begin rate_words = 5'd9;  pad_byte = 8'h01; end // Keccak-512 (72B)
            4'd4:    begin rate_words = 5'd18; pad_byte = 8'h06; end // SHA3-224 (144B)
            4'd5:    begin rate_words = 5'd17; pad_byte = 8'h06; end // SHA3-256 (136B)
            4'd6:    begin rate_words = 5'd13; pad_byte = 8'h06; end // SHA3-384 (104B)
            4'd7:    begin rate_words = 5'd9;  pad_byte = 8'h06; end // SHA3-512 (72B)
            4'd8:    begin rate_words = 5'd21; pad_byte = 8'h1F; end // SHAKE-128 (168B)
            4'd9:    begin rate_words = 5'd17; pad_byte = 8'h1F; end // SHAKE-256 (136B)
            default: begin rate_words = 5'd17; pad_byte = 8'h06; end
        endcase
    end

    assign rate_words_out = rate_words;

    // ========================================================================
    // 3. Khối tổ hợp Pad & Byte-Mask 64-bit (Gộp trực tiếp trước thanh ghi)
    // ========================================================================
    reg [63:0] word_masked;
    integer b;

    always @(*) begin
        word_masked = 64'd0;
        pad_in_word = 1'b0;

        if (in_last && (in_keep != 8'hFF)) begin
            // Word cuối còn chỗ trống (bao gồm cả chuỗi rỗng in_keep == 8'h00)
            pad_in_word = 1'b1;
            for (b = 0; b < 8; b = b + 1) begin
                if (in_keep[b]) begin
                    word_masked[8*b +: 8] = in_data[8*b +: 8];
                end else if ((b == 0) ? (in_keep[0] == 1'b0) : (in_keep[b] == 1'b0 && in_keep[b-1] == 1'b1)) begin
                    word_masked[8*b +: 8] = pad_byte;
                end else begin
                    word_masked[8*b +: 8] = 8'h00;
                end
            end
        end else begin
            // Word giữa thông điệp hoặc word cuối đầy khít 8 byte (in_keep == 8'hFF)
            pad_in_word = 1'b0;
            for (b = 0; b < 8; b = b + 1) begin
                word_masked[8*b +: 8] = in_keep[b] ? in_data[8*b +: 8] : 8'h00;
            end
        end
    end

    // ========================================================================
    // 4. Tính toán mặt nạ XOR cho từng lane trong vùng Rate (0..20)
    //    Cho phép Absorb/Pad_only và chèn 0x80 (cmd_pad_end) diễn ra đồng thời
    // ========================================================================
    reg [63:0] lane_xor [0:20];
    integer i;

    always @(*) begin
        for (i = 0; i < 21; i = i + 1) begin
            lane_xor[i] = 64'd0;
            if (cmd_absorb && (word_idx == i[4:0]))
                lane_xor[i] = lane_xor[i] ^ word_masked;
            if (cmd_pad_only && (word_idx == i[4:0]))
                lane_xor[i] = lane_xor[i] ^ {56'd0, pad_byte};
            if (cmd_pad_end && ((rate_words - 5'd1) == i[4:0]))
                lane_xor[i] = lane_xor[i] ^ 64'h8000_0000_0000_0000;
        end
    end

    // ========================================================================
    // 5. Cập nhật đồng bộ Thanh ghi Trạng thái 1600-bit duy nhất
    // ========================================================================
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state_reg <= 1600'd0;
        end else if (cmd_clear) begin
            state_reg <= 1600'd0;
        end else if (cmd_permute) begin
            state_reg <= round_out;
        end else if (cmd_squeeze_shift) begin
            // Xoay vòng các lane trong vùng Rate (0 .. rate_words-1), giữ nguyên Capacity
            for (i = 0; i < 21; i = i + 1) begin
                if (i[4:0] < (rate_words - 5'd1))
                    state_reg[64*i +: 64] <= state_reg[64*(i+1) +: 64];
                else if (i[4:0] == (rate_words - 5'd1))
                    state_reg[64*i +: 64] <= state_reg[63:0];
            end
        end else if (cmd_absorb || cmd_pad_only || cmd_pad_end) begin
            for (i = 0; i < 21; i = i + 1) begin
                state_reg[64*i +: 64] <= state_reg[64*i +: 64] ^ lane_xor[i];
            end
        end
    end

endmodule
