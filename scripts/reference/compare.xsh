use differential

let count = differential.compare(p".work/tmp/standard-population.json".read_text()?,
                                 p".work/tmp/compact-population.json".read_text()?)?
print f"{count} event payloads, group assignments and 12 application results agree"
