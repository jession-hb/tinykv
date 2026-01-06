#!/bin/bash

# TinyKV 测试脚本 - 支持交互式选择测试、分别记录日志、统计结果

# 可用测试列表
declare -a AVAILABLE_TESTS=(
    "TestConfChangeRemoveLeader3B"
    "TestSplitRecoverManyClients3B"
    "TestConfChangeRecoverManyClients3B"
    "TestSplitConfChangeSnapshotUnreliableRecover3B"
    "TestConfChangeSnapshotUnreliableRecover3B"
    "TestSplitConfChangeSnapshotUnreliableRecoverConcurrentPartition3B"
    "TestConfChangeUnreliableRecover3B"
    "TestSplitRecover3B"
)

# 颜色定义 (仅在终端中启用)
if [ -t 1 ]; then
    RED='\033[0;31m'
    GREEN='\033[0;32m'
    YELLOW='\033[1;33m'
    BLUE='\033[0;34m'
    NC='\033[0m'
else
    RED=''
    GREEN=''
    YELLOW=''
    BLUE=''
    NC=''
fi

# 打印带颜色的消息
print_info() {
    echo -e "${BLUE}[INFO]${NC} $1"
}

print_success() {
    echo -e "${GREEN}[SUCCESS]${NC} $1"
}

print_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

print_warning() {
    echo -e "${YELLOW}[WARNING]${NC} $1"
}

# 显示可用测试列表
show_tests() {
    echo "=========================================="
    echo "         可用的测试列表"
    echo "=========================================="
    for i in "${!AVAILABLE_TESTS[@]}"; do
        idx=$((i+1))
        echo -e "  ${GREEN}$idx${NC}. ${AVAILABLE_TESTS[$i]}"
    done
    echo "  ${GREEN}a${NC}. 运行所有测试"
    echo "  ${GREEN}q${NC}. 退出"
    echo "=========================================="
}

# 获取用户选择的测试
select_tests() {
    show_tests
    echo ""
    read -p "请选择要运行的测试 (可多选，如 1 3 5 或 a): " selection

    # 解析选择
    SELECTED_TESTS=()

    if [[ "$selection" == "q" ]]; then
        print_info "退出测试"
        exit 0
    fi

    if [[ "$selection" == "a" ]]; then
        SELECTED_TESTS=("${AVAILABLE_TESTS[@]}")
        print_info "将运行所有测试"
    else
        # 解析空格分隔的数字
        for num in $selection; do
            idx=$((num-1))
            if [[ $idx -ge 0 && $idx -lt ${#AVAILABLE_TESTS[@]} ]]; then
                SELECTED_TESTS+=("${AVAILABLE_TESTS[$idx]}")
            else
                print_warning "无效的选择: $num"
            fi
        done
    fi

    if [[ ${#SELECTED_TESTS[@]} -eq 0 ]]; then
        print_error "没有选择有效的测试"
        exit 1
    fi

    echo ""
    print_info "已选择的测试:"
    for test in "${SELECTED_TESTS[@]}"; do
        echo "  - $test"
    done
    echo ""
}

# 运行单个测试
run_single_test() {
    local test_name=$1
    local test_dir=$2
    local run_id=$3

    logfile="${test_dir}/${run_id}.log"

    # 清理临时文件
    rm -rf /tmp/*test-raftstore*

    # 运行测试
    start=$(date +%s)
    (GO111MODULE=on go test -v --count=1 --parallel=1 -p=1 ./kv/test_raftstore -run "^${test_name}$" 2>&1 || true) > "$logfile" 2>&1
    end=$(date +%s)

    # 分析结果
    local pass_count=$(grep -c -i "PASS" "$logfile" 2>/dev/null | tr -d '\n' || echo "0")
    local fail_count=$(grep -c -i "FAIL" "$logfile" 2>/dev/null | tr -d '\n' || echo "0")
    local panic_count=$(grep -c -i "panic" "$logfile" 2>/dev/null | tr -d '\n' || echo "0")
    local runtime=$((end-start))

    # 获取panic信息
    local panic_info=$(grep -m 1 -i "panic" "$logfile" 2>/dev/null | head -c 100 || echo "")

    # 确定测试状态
    local status="PASS"
    if [[ $fail_count -gt 0 || $panic_count -gt 0 ]]; then
        status="FAIL"
    fi

    echo "$run_id $pass_count $fail_count $panic_count $runtime ${status}"
    if [[ -n "$panic_info" ]]; then
        echo "panic_info: $panic_info"
    fi

    return 0
}

# 主程序
main() {
    print_info "TinyKV 测试脚本启动"
    echo ""

    # 获取用户选择
    select_tests

    # 配置参数
    echo ""
    read -p "请输入运行次数 (默认50): " times_input
    times=${times_input:-50}

    read -p "是否在测试后删除临时文件? (y/n, 默认n): " clean_tmp
    clean_tmp=${clean_tmp:-n}

    # 创建输出目录
    if [ ! -d "./test_output" ]; then
        mkdir -p "./test_output"
    fi

    # 为每个测试创建统计
    declare -A test_stats
    for test in "${SELECTED_TESTS[@]}"; do
        test_stats["${test}_pass"]=0
        test_stats["${test}_fail"]=0
        test_stats["${test}_panic"]=0
        test_stats["${test}_total_time"]=0
    done

    # 遍历每个选中的测试
    for test in "${SELECTED_TESTS[@]}"; do
        echo ""
        print_info "=========================================="
        print_info "开始测试: $test"
        print_info "=========================================="

        test_dir="test_output/$(date +%Y%m%d)/${test}"
        if [ ! -d "$test_dir" ]; then
            mkdir -p "$test_dir"
        fi

        summary_file="${test_dir}/summary.log"
        echo "run_id pass_count fail_count panic_count runtime status" > "$summary_file"

        for i in $(seq 1 $times); do
            echo ""
            print_info "运行 $test: 第 $i/$times 次"

            result=$(run_single_test "$test" "$test_dir" "$i")
            echo "$result" >> "$summary_file"

            # 解析结果
            run_id=$(echo "$result" | head -1 | awk '{print $1}')
            pass_count=$(echo "$result" | head -1 | awk '{print $2}')
            fail_count=$(echo "$result" | head -1 | awk '{print $3}')
            panic_count=$(echo "$result" | head -1 | awk '{print $4}')
            runtime=$(echo "$result" | head -1 | awk '{print $5}')
            status=$(echo "$result" | head -1 | awk '{print $6}')

            # 更新统计
            if [[ "$status" == "PASS" ]]; then
                test_stats["${test}_pass"]=$((${test_stats["${test}_pass"]} + 1))
                print_success "  第 $i 次: PASS (${runtime}s)"
            else
                test_stats["${test}_fail"]=$((${test_stats["${test}_fail"]} + 1))
                print_error "  第 $i 次: FAIL (${runtime}s)"
                # 如果失败，保留日志（默认保留）
            fi

            test_stats["${test}_panic"]=$((${test_stats["${test}_panic"]} + panic_count))
            test_stats["${test}_total_time"]=$((${test_stats["${test}_total_time"]} + runtime))

            # 清理临时文件
            if [[ "$clean_tmp" == "y" ]]; then
                rm -rf /tmp/*test-raftstore*
            fi

            sleep 1
        done

        echo ""
        print_info "测试 $test 完成!"
    done

    # 输出总统计
    echo ""
    print_info "=========================================="
    print_info "           测试统计汇总"
    print_info "=========================================="

    echo ""
    printf "%-55s %10s %10s %10s\n" "测试名称" "成功次数" "失败次数" "Panic次数"
    echo "----------------------------------------------------------------------"

    total_all_pass=0
    total_all_fail=0
    total_all_panic=0

    for test in "${SELECTED_TESTS[@]}"; do
        pass=${test_stats["${test}_pass"]}
        fail=${test_stats["${test}_fail"]}
        panic=${test_stats["${test}_panic"]}
        total_time=${test_stats["${test}_total_time"]}

        printf "%-55s %10d %10d %10d\n" "$test" "$pass" "$fail" "$panic"

        total_all_pass=$((total_all_pass + pass))
        total_all_fail=$((total_all_fail + fail))
        total_all_panic=$((total_all_panic + panic))
    done

    echo "----------------------------------------------------------------------"
    printf "%-55s %10d %10d %10d\n" "总计" "$total_all_pass" "$total_all_fail" "$total_all_panic"
    echo ""

    # 成功率统计
    total_runs=$((total_all_pass + total_all_fail))
    if [[ $total_runs -gt 0 ]]; then
        success_rate=$((total_all_pass * 100 / total_runs))
        print_info "总成功率: ${success_rate}%"
    fi

    print_info "所有日志已保存到: test_output/$(date +%Y%m%d)/"
    print_info "每个测试的详情请查看对应的 summary.log 文件"
    echo ""
}

# 快速运行模式 (命令行参数)
if [[ $# -gt 0 ]]; then
    case $1 in
        --help|-h)
            echo "用法: $0 [选项]"
            echo ""
            echo "选项:"
            echo "  --help, -h     显示帮助信息"
            echo "  --all          运行所有测试"
            echo "  --list         列出可用测试"
            echo "  无参数          交互式选择模式"
            exit 0
            ;;
        --list)
            show_tests
            exit 0
            ;;
        --all)
            SELECTED_TESTS=("${AVAILABLE_TESTS[@]}")
            times=${2:-50}
            ;;
        *)
            # 检查是否是测试名称
            if [[ " ${AVAILABLE_TESTS[*]} " =~ " $1 " ]]; then
                SELECTED_TESTS=("$1")
                times=${2:-50}
            else
                print_error "未知参数: $1"
                exit 1
            fi
            ;;
    esac
else
    main
fi
