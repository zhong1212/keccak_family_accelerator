// ============================================================================
// Module: keccak_top
// Description: Khối đỉnh Keccak-f kiến trúc hợp nhất (giao tiếp 64-bit).
// ============================================================================
module keccak_top (
    input  wire        clk,
    input  wire        rst_n,
    input  wire [3:0]  mode,
    input  wire        init,
    input  wire [63:0] in_data,
    input  wire [7:0]  in_keep,
    input  wire        in_valid,
    input  wire        in_last,
    output wire        in_ready,
    output wire [63:0] out_data,
    output wire        out_valid,
    input  wire        out_ready,
    output wire        done
);

    wire       cmd_clear;
    wire       cmd_absorb;
    wire       cmd_pad_only;
    wire       cmd_pad_end;
    wire       cmd_permute;
    wire       cmd_squeeze_shift;
    wire [4:0] word_idx;
    wire [4:0] round_idx;
    wire       pad_in_word;
    wire [4:0] rate_words;

    keccak_ctrl u_ctrl (
        .clk               (clk),
        .rst_n             (rst_n),
        .mode              (mode),
        .init              (init),
        .in_valid          (in_valid),
        .in_last           (in_last),
        .in_ready          (in_ready),
        .out_valid         (out_valid),
        .out_ready         (out_ready),
        .done              (done),
        .pad_in_word       (pad_in_word),
        .rate_words        (rate_words),
        .cmd_clear         (cmd_clear),
        .cmd_absorb        (cmd_absorb),
        .cmd_pad_only      (cmd_pad_only),
        .cmd_pad_end       (cmd_pad_end),
        .cmd_permute       (cmd_permute),
        .cmd_squeeze_shift (cmd_squeeze_shift),
        .word_idx          (word_idx),
        .round_idx         (round_idx)
    );

    keccak_datapath u_datapath (
        .clk               (clk),
        .rst_n             (rst_n),
        .mode              (mode),
        .in_data           (in_data),
        .in_keep           (in_keep),
        .in_last           (in_last),
        .cmd_clear         (cmd_clear),
        .cmd_absorb        (cmd_absorb),
        .cmd_pad_only      (cmd_pad_only),
        .cmd_pad_end       (cmd_pad_end),
        .cmd_permute       (cmd_permute),
        .cmd_squeeze_shift (cmd_squeeze_shift),
        .word_idx          (word_idx),
        .round_idx         (round_idx),
        .pad_in_word       (pad_in_word),
        .rate_words_out    (rate_words),
        .out_data          (out_data)
    );

endmodule
