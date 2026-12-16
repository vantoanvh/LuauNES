// Summarizes a lute --profile trace (Chrome trace events): self time per function, top 25.
import { readFileSync } from "node:fs";

const events = JSON.parse(readFileSync(process.argv[2], "utf8")).traceEvents;
const stack = [];
const selfTime = new Map();
for (const event of events) {
	const key = `${event.name} ${event.args.file.replace(/^.*Core\//, "")}:${event.args.line}`;
	if (event.ph === "B") {
		stack.push({ key, start: event.ts, children: 0 });
	} else {
		const frame = stack.pop();
		const duration = event.ts - frame.start;
		selfTime.set(frame.key, (selfTime.get(frame.key) ?? 0) + duration - frame.children);
		if (stack.length) stack[stack.length - 1].children += duration;
	}
}
const total = [...selfTime.values()].reduce((a, b) => a + b, 0);
for (const [key, time] of [...selfTime].sort((a, b) => b[1] - a[1]).slice(0, 25)) {
	console.log(`${((100 * time) / total).toFixed(1).padStart(5)}% ${key}`);
}
