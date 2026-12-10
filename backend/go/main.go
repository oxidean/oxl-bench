package main

import (
	"context"
	"fmt"
	"os"
	"strconv"
)

func main() {
	if len(os.Args) > 1 && os.Args[1] == "child" {
		if len(os.Args) != 5 {
			fmt.Fprintln(os.Stderr, "usage: bench-go child CASE SEED SIZE")
			os.Exit(2)
		}
		seed, e := strconv.ParseUint(os.Args[3], 10, 64)
		if e != nil {
			fmt.Fprintln(os.Stderr, e)
			os.Exit(2)
		}
		size, e := strconv.ParseUint(os.Args[4], 10, 64)
		if e != nil {
			fmt.Fprintln(os.Stderr, e)
			os.Exit(2)
		}
		value, e := workload(os.Args[2], seed, size)
		if e != nil {
			fmt.Fprintln(os.Stderr, e)
			os.Exit(2)
		}
		fmt.Println(value)
		return
	}
	if e := newServer().serve(context.Background()); e != nil {
		fmt.Fprintln(os.Stderr, e)
		os.Exit(1)
	}
}
