const config = {
    staked_ratio: c => 16.5/100
};

const simulation = require("./adaptive")(config);

var r = simulation.adaptive(0);

console.log(r);
