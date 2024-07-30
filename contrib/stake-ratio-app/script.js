document.addEventListener("DOMContentLoaded", function() {
    const firstCycle = 745;
    var cyclesToHit = [];
    const cachedData = {};

    // Load cached data from local storage
    function loadCachedData() {
        const cached = localStorage.getItem('cachedData');
        if (cached) {
            Object.assign(cachedData, JSON.parse(cached));
        }
    }

    // Save cached data to local storage
    function saveCachedData() {
        localStorage.setItem('cachedData', JSON.stringify(cachedData));
    }

    async function getLastCycle() {
	try {
            const response = await fetch(`https://api.tzkt.io/v1/head`);
	    if (response.status == 429) { // Rate limited
		console.error('Error fetching data: rate limit exceeded. Resuming in 2 seconds.');
		setTimeout(fetchData(value), 2000);
	    }
	    else if (!response.ok) {
		throw new Error(`Response status: ${response.status}`);
	    }
            const data = await response.json();
            return data.cycle;
        } catch (error) {
            console.error('Error fetching data:', error);
            return null;
        }
    }

    // Function to fetch data for a specific value
    async function fetchData(value) {
        if (cachedData[value] !== undefined) {
            return cachedData[value];
        }

        try {
            const response = await fetch(`https://api.tzkt.io/v1/statistics/cyclic?cycle=${value}&select=totalFrozen,totalSupply`);
	    if (response.status == 429) { // Rate limited
		console.error('Error fetching data: rate limit exceeded. Resuming in 2 seconds.');
		setTimeout(fetchData(value), 2000);
	    }
	    else if (!response.ok) {
		throw new Error(`Response status: ${response.status}`);
	    }
            const data = await response.json();
            cachedData[value] = 100 * data[0].totalFrozen / data[0].totalSupply;
	    console.log(`value: ${cachedData[value]}`);
            saveCachedData();
            return cachedData[value];
        } catch (error) {
            console.error('Error fetching data:', error);
            return null;
        }
    }

    // Function to fetch data for all values
    async function fetchAllData() {
	const lastCycle = await getLastCycle();
	cyclesToHit = Array.from({ length: lastCycle - firstCycle }, (_, i) => firstCycle + i);
        const promises = cyclesToHit.map(value => fetchData(value));
        return await Promise.all(promises);
    }

    // Function to create the chart
    async function createChart() {
        loadCachedData();

        const values = await fetchAllData();

        const ctx = document.getElementById('myChart').getContext('2d');
        const labels = cyclesToHit.map(value => `Cycle ${value}`);

        const myChart = new Chart(ctx, {
            type: 'line', // You can change this to 'bar', 'pie', etc.
            data: {
                labels: labels, // The labels for your X-axis
                datasets: [{
                    label: 'Stake ratio (%)',
                    data: values, // The data for your Y-axis
                    backgroundColor: 'rgba(75, 192, 192, 0.2)',
                    borderColor: 'rgba(75, 192, 192, 1)',
                    borderWidth: 1
                }]
            },
            options: {
                scales: {
                    y: {
                        beginAtZero: true
                    }
                }
            }
        });
    }

    createChart();
});
