# developing its-log


# hunting memory leaks

Early its-log had a memory leak. It was this one:

https://www.gopherguides.com/articles/golang-goroutine-leak-profile

We zeroed in on this by adding 

```
defer goleak.VerifyNone(t)
```

to unit tests. Then, we made sure it worked the way we expected through simulation.


First, run its-log under the debugger. If you open the directory `121-its-log` in VS Code, the launch profile should be configured such that you can hit `F5` and be good to go. (If not, first figure out how to run its-log under the debugger...)

Clear out any old test data from your local env:

```
rm -rf ~/.its-log/data/* ~/.its-log/archive/*
```

Create an activate a .venv in your shell.

In ops/containers/e2e, source in the requirements.txt. 

Now, before running the simulator, snapshot the heap. In debug mode, its-log exposes Golang profiling tools.

```
curl -s http://localhost:8888/debug/pprof/heap > start.pb.gz
```

Then, run the BBAPI simulator.

```
python sim.py --start_month 1 --end_month 8 --daily_lower 1000 --daily_upper 2000
```

This will give you 8 months simulated at between 1000 and 2000 events/day. At the end of every day (and month), Starlark-based ETLs will run. 

After (say) a few days of simulated execution, grab another snapshot:

```
curl -s http://localhost:8888/debug/pprof/heap > end.pb.gz
```

With these two heap snapshots, you can now view either one invidually, or you can diff them.

```
go tool pprof -http=:8080 -diff_base=start.pb.gz end.pb.gz
```

Grabbing several snapshots allows for comparing start to points 1, 2, 3... or, you can compare 2 and 3, or ... or ... 

