// Prints the version it was built with and the platform it runs on.
package main

import (
	"fmt"
	"runtime"
)

// Set at build time with -ldflags "-X main.version=..."
var version = "dev"

func main() {
	fmt.Printf("version=%s os=%s arch=%s\n", version, runtime.GOOS, runtime.GOARCH)
}
