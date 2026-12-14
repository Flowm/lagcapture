# The order here is also the lexical order asc uses for each set.
shots="1Frame 2Results 3Compare 4Regions"
types="IPHONE_61 IPHONE_67"

size() {
    case "$1" in
        IPHONE_61) echo "1206 2622" ;;
        IPHONE_67) echo "1320 2868" ;;
        *) return 1 ;;
    esac
}
