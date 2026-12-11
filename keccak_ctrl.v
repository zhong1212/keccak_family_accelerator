// ============================================================================
// Module: keccak_ctrl
// Description: FSM trung tâm điều khiển keccak_datapath.
//              Dùng chung 1 bộ đếm cnt[4:0] cho Absorb, Permute (0..23) và Squeeze.
//              Hỗ trợ ngắt/xóa đồng bộ tức thì qua tín hiệu init.
// ============================================================================

module keccak_ctrl (
    input  wire       clk,
    input  wire       rst_n,

    // Giao tiếp điều khiển bên ngoài
    input  wire [3:0] mode,
    input  wire       init,
    input  wire       in_valid,
    input  wire       in_last,
    output wire       in_ready,
    output wire       out_valid,
    input  wire       out_ready,
    output reg        done,

    // Phản hồi từ keccak_datapath
    input  wire       pad_in_word,
    input  wire [4:0] rate_words,

    // Lệnh điều khiển gửi sang keccak_datapath
    output reg        cmd_clear,
    output reg        cmd_absorb,
    output reg        cmd_pad_only,
    output reg        cmd_pad_end,
    output reg        cmd_permute,
    output reg        cmd_squeeze_shift,
    output wire [4:0] word_idx,
    output wire [4:0] round_idx
);

    localparam [2:0] S_IDLE      = 3'd0,
                     S_ABSORB    = 3'd1,
                     S_PAD_EXTRA = 3'd2,
                     S_PERMUTE   = 3'd3,
                     S_SQUEEZE   = 3'd4;

    reg [2:0] state;
    reg [4:0] cnt;           // Bộ đếm dùng chung: word_idx / round_idx / squeeze_cnt
    reg       pad_pending;   // 1 nếu word cuối 8B đầy khít ranh giới Rate, cần thêm block đệm
    reg       is_last_block;

    // Giải mã độ dài đầu ra (tính theo word 64-bit) và cờ XOF (SHAKE)
    reg [4:0] out_words;
    reg       is_xof;

    always @(*) begin
        case (mode)
            4'd0:    begin out_words = 5'd4; is_xof = 1'b0; end // Keccak-224 (28B -> 4 words)
            4'd1:    begin out_words = 5'd4; is_xof = 1'b0; end // Keccak-256 (32B -> 4 words)
            4'd2:    begin out_words = 5'd6; is_xof = 1'b0; end // Keccak-384 (48B -> 6 words)
            4'd3:    begin out_words = 5'd8; is_xof = 1'b0; end // Keccak-512 (64B -> 8 words)
            4'd4:    begin out_words = 5'd4; is_xof = 1'b0; end // SHA3-224 (28B -> 4 words)
            4'd5:    begin out_words = 5'd4; is_xof = 1'b0; end // SHA3-256 (32B -> 4 words)
            4'd6:    begin out_words = 5'd6; is_xof = 1'b0; end // SHA3-384 (48B -> 6 words)
            4'd7:    begin out_words = 5'd8; is_xof = 1'b0; end // SHA3-512 (64B -> 8 words)
            4'd8:    begin out_words = 5'd0; is_xof = 1'b1; end // SHAKE-128 (XOF)
            4'd9:    begin out_words = 5'd0; is_xof = 1'b1; end // SHAKE-256 (XOF)
            default: begin out_words = 5'd4; is_xof = 1'b0; end
        endcase
    end

    assign word_idx  = cnt;
    assign round_idx = cnt;
    assign in_ready  = (state == S_ABSORB)  && !init;
    assign out_valid = (state == S_SQUEEZE) && !init;

    // ========================================================================
    // 1. Mạch tổ hợp phát lệnh điều khiển Datapath
    // ========================================================================
    always @(*) begin
        cmd_clear         = 1'b0;
        cmd_absorb        = 1'b0;
        cmd_pad_only      = 1'b0;
        cmd_pad_end       = 1'b0;
        cmd_permute       = 1'b0;
        cmd_squeeze_shift = 1'b0;

        if (init) begin
            cmd_clear = 1'b1;
        end else begin
            case (state)
                S_ABSORB: begin
                    if (in_valid) begin
                        cmd_absorb = 1'b1;
                        if (in_last && pad_in_word) begin
                            cmd_pad_end = 1'b1;
                        end
                    end
                end

                S_PAD_EXTRA: begin
                    cmd_pad_only = 1'b1;
                    cmd_pad_end  = 1'b1;
                end

                S_PERMUTE: begin
                    cmd_permute = 1'b1;
                end

                S_SQUEEZE: begin
                    if (out_ready) begin
                        if (is_xof || (cnt < (out_words - 5'd1))) begin
                            cmd_squeeze_shift = 1'b1;
                        end
                    end
                end

                default: ;
            endcase
        end
    end

    // ========================================================================
    // 2. Chuyển trạng thái đồng bộ FSM
    // ========================================================================
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state         <= S_IDLE;
            cnt           <= 5'd0;
            pad_pending   <= 1'b0;
            is_last_block <= 1'b0;
            done          <= 1'b0;
        end else if (init) begin
            // Đồng bộ khởi tạo lại phiên băm mới từ bất kỳ trạng thái nào
            state         <= S_ABSORB;
            cnt           <= 5'd0;
            pad_pending   <= 1'b0;
            is_last_block <= 1'b0;
            done          <= 1'b0;
        end else begin
            done <= 1'b0;

            case (state)
                S_IDLE: begin
                    cnt           <= 5'd0;
                    pad_pending   <= 1'b0;
                    is_last_block <= 1'b0;
                end

                S_ABSORB: begin
                    if (in_valid) begin
                        if (in_last) begin
                            if (pad_in_word) begin
                                // Đã chèn xong cả pad_byte lẫn 0x80 ngay nhịp này
                                is_last_block <= 1'b1;
                                pad_pending   <= 1'b0;
                                cnt           <= 5'd0;
                                state         <= S_PERMUTE;
                            end else if (cnt == (rate_words - 5'd1)) begin
                                // Word cuối 8B nằm khít cuối Rate -> Permute trước rồi pad block mới
                                is_last_block <= 1'b0;
                                pad_pending   <= 1'b1;
                                cnt           <= 5'd0;
                                state         <= S_PERMUTE;
                            end else begin
                                // Word cuối 8B nhưng còn lane trống trong block -> sang S_PAD_EXTRA
                                cnt   <= cnt + 5'd1;
                                state <= S_PAD_EXTRA;
                            end
                        end else begin
                            if (cnt == (rate_words - 5'd1)) begin
                                is_last_block <= 1'b0;
                                pad_pending   <= 1'b0;
                                cnt           <= 5'd0;
                                state         <= S_PERMUTE;
                            end else begin
                                cnt <= cnt + 5'd1;
                            end
                        end
                    end
                end

                S_PAD_EXTRA: begin
                    is_last_block <= 1'b1;
                    pad_pending   <= 1'b0;
                    cnt           <= 5'd0;
                    state         <= S_PERMUTE;
                end

                S_PERMUTE: begin
                    if (cnt == 5'd23) begin
                        cnt <= 5'd0;
                        if (pad_pending) begin
                            state <= S_PAD_EXTRA;
                        end else if (is_last_block) begin
                            state <= S_SQUEEZE;
                        end else begin
                            state <= S_ABSORB;
                        end
                    end else begin
                        cnt <= cnt + 5'd1;
                    end
                end

                S_SQUEEZE: begin
                    if (out_ready) begin
                        if (!is_xof && (cnt == (out_words - 5'd1))) begin
                            cnt   <= 5'd0;
                            done  <= 1'b1;
                            state <= S_IDLE;
                        end else if (is_xof && (cnt == (rate_words - 5'd1))) begin
                            // Đã xoay hết 1 vòng Rate -> state_reg quay về nguyên trạng để Permute tiếp
                            cnt   <= 5'd0;
                            state <= S_PERMUTE;
                        end else begin
                            cnt <= cnt + 5'd1;
                        end
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
