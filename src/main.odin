package main

import "core:os"
import "exp:driver"

main :: proc() {
	os.exit(driver.run_cli(os.args))
}
