package main

import (
	"bufio"
	"fmt"
	"hash/fnv"
	"os"
	"regexp"
)

// 256-color ANSI escape helpers
func color256(code int, text string) string {
	return fmt.Sprintf("\033[38;5;%dm%s\033[0m", code, text)
}

// Curated palette of visually distinct, readable 256-color codes.
// Avoids colors too close to the gray timestamp/dim or to black/white.
var palette = []int{
	75, 114, 180, 139, 73, 215, 147, 109, 174, 149,
	203, 110, 182, 214, 71, 167, 105, 177, 208, 79,
	133, 81, 220, 168, 116, 197, 142, 69, 173, 85,
}

// getModuleColor returns a stable color for a module name by hashing it.
func getModuleColor(module string) int {
	h := fnv.New32a()
	h.Write([]byte(module))
	return palette[int(h.Sum32())%len(palette)]
}

var lineRe = regexp.MustCompile(`^(\d{2}:\d{2}:\d{2}\.\d{3})(:\s*)(\S+:)(.*)$`)

const (
	timestampColor = 243 // medium gray for timestamp
	dimColor       = 240 // dark gray for non-log lines
)

func main() {
	scanner := bufio.NewScanner(os.Stdin)
	buf := make([]byte, 0, 1024*1024)
	scanner.Buffer(buf, 1024*1024)

	for scanner.Scan() {
		line := scanner.Text()
		m := lineRe.FindStringSubmatch(line)
		if m == nil {
			// Non-log line — dim gray
			fmt.Println(color256(dimColor, line))
			continue
		}
		timestamp := m[1]
		sep := m[2]
		module := m[3]
		rest := m[4]

		fmt.Print(color256(timestampColor, timestamp+sep))
		fmt.Print(color256(getModuleColor(module), module))
		fmt.Println(rest)
	}
}
