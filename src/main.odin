// ardoise: a terminal that keeps your shells alive. src/md/README.md says how it is built.
package ardoise

import "core:fmt"
import "core:os"

APP_VERSION :: "0.1.0"
APP_NAME    :: "ardoise"

main :: proc() {
	fmt.println(APP_NAME, APP_VERSION, len(os.args))
}
