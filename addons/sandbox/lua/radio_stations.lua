local radio_stations = {}
radio_stations.List = {
	{
		Key = "radio_paradise",
		Name = "Radio Paradise",
		Genre = "eclectic",
		Url = "http://stream-dc1.radioparadise.com/rp_192m.ogg",
	},
	{
		Key = "wcpe",
		Name = "WCPE",
		Genre = "classical",
		Url = "http://audio-ogg.ibiblio.org:8000/wcpe.ogg",
	},
	{
		Key = "jazzw3",
		Name = "JazzW3",
		Genre = "jazz",
		Url = "https://air.jazz.w3.at/jazzw3.ogg",
	},
	{
		Key = "grooveline",
		Name = "Grooveline",
		Genre = "electronic",
		Url = "http://radio.grooveline.org:8000/auto",
	},
	{
		Key = "campus_bxl",
		Name = "Radio Campus Brussels",
		Genre = "eclectic",
		Url = "https://www.radiocampus.be/stream/stream_hi.ogg",
	},
	{
		Key = "kohina",
		Name = "Kohina",
		Genre = "chiptune",
		Url = "https://kohina.duckdns.org/icecast/stream.ogg",
	},
	{
		Key = "cvgm",
		Name = "CVGM",
		Genre = "chiptune",
		Url = "https://slacker.cvgm.net/cvgm128.ogg",
	},
	{
		Key = "modstation",
		Name = "The ModStation",
		Genre = "tracker music",
		Url = "https://broadcast.sonologic.net/modstation.ogg",
	},
	{
		Key = "fallout",
		Name = "Fallout.fm",
		Genre = "game radio",
		Url = "http://fallout.fm:8000/falloutfm1.ogg",
	},
	{
		Key = "onda_rossa",
		Name = "Radio Onda Rossa",
		Genre = "talk",
		Url = "https://s.streampunk.cc/ondarossa.ogg",
	},
}

function radio_stations.Find(key)
	for i, station in ipairs(radio_stations.List) do
		if station.Key == key then return station, i end
	end
end

function radio_stations.GetNext(key, offset)
	local _, i = radio_stations.Find(key)
	local count = #radio_stations.List
	return radio_stations.List[((i or 1) - 1 + offset) % count + 1].Key
end

function radio_stations.GetUrl(key_or_url)
	for _, station in ipairs(radio_stations.List) do
		if station.Key == key_or_url then return station.Url end
	end

	assert(
		key_or_url:starts_with("http://") or key_or_url:starts_with("https://"),
		"unknown radio station " .. key_or_url
	)
	return key_or_url
end

return radio_stations
